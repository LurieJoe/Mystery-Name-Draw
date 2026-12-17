-- 0033_reminder_needs_an_invitation.sql
--
-- A reminder must never be the first thing somebody hears.
--
-- The registration reminder held back anybody whose invitation was
-- still sitting in the queue. That was written in November after four
-- sends were refused for going too fast and one person was asked to
-- hurry up and register for an exchange they had not yet been told
-- about. It fixed that, and left the larger hole open: somebody with
-- no invitation row at all passed straight through, because "no
-- invitation pending" is true both for a person who has had theirs
-- and for a person who was never sent one.
--
-- On 17 December 2026 that reached real people. Three duplicate
-- exchanges, created a minute apart on 25 November by the
-- Edit-Exchange create bug and never invited from, hit their deadline
-- minus two on the same cron tick and emailed five family members
-- "you aren't in yet" about exchanges that existed only by accident.
--
-- The guard is now the positive one: an invitation has to have been
-- sent, and sent successfully, before we chase anybody about it.

create or replace function queue_due_notifications()
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_e exchanges;
  v_i invitees;
  v_m record;
  v_reminders int := 0;
  v_closed int := 0;
  v_draw_reminders int := 0;
  v_event_reminders int := 0;
  v_reveal_prompts int := 0;
  v_messages int := 0;
  v_before int;
begin
  for v_e in
    select * from exchanges where drawn_at is null
  loop
    -- ----------------------------------------------------------------
    -- Two days before the deadline, to whoever has not registered
    -- ----------------------------------------------------------------
    if v_e.remind_before_registration_deadline
       and registration_is_open(v_e.id)
       and local_morning_passed(v_e.id, v_e.registration_deadline - 2)
    then
      for v_i in
        select * from invitees
        where exchange_id = v_e.id
          and status <> 'Registered'
          and not is_organizer
          /*
           * Never the first word.
           *
           * A reminder is a second word to somebody who has had a
           * first, so it goes only to people an invitation has
           * actually reached.
           *
           * This used to be the weaker test: hold back anybody whose
           * invitation was still queued. That stops a reminder
           * overtaking an invitation, which was the November problem,
           * but it lets one through to somebody with no invitation at
           * all - and that is strictly worse, because "last call, you
           * aren't in yet" becomes the first thing the app ever says
           * to them about an exchange they have never heard of.
           *
           * It happened on 17 December 2026. Three duplicate
           * exchanges, made by a create bug three weeks earlier and
           * never invited from, reached their deadline minus two and
           * chased five real people who had no idea any of them
           * existed. Deleting the duplicates fixed that morning; this
           * is what stops the next one.
           *
           * The cost is deliberate and small: somebody the organizer
           * added to the list and then invited by their own means
           * will not be chased by us either. That case has a
           * supported answer, which is to press the button that
           * sends the invitations.
           */
          and exists (
            select 1 from notifications n
            where n.invitee_id = invitees.id
              and n.kind = 'invitation'
              and n.sent_at is not null
          )
      loop
        select count(*) into v_before from notifications
        where exchange_id = v_e.id and kind = 'registration_reminder';

        perform queue_notification(
          v_e.id, v_i.id, v_i.email, 'registration_reminder');

        if (select count(*) from notifications
            where exchange_id = v_e.id
              and kind = 'registration_reminder') > v_before then
          v_reminders := v_reminders + 1;
        end if;
      end loop;
    end if;

    -- ----------------------------------------------------------------
    -- The morning after the deadline: registration has closed
    -- ----------------------------------------------------------------
    if not registration_is_open(v_e.id)
       and local_morning_passed(v_e.id, v_e.registration_deadline + 1)
    then
      -- The organizer hears either way: a roll call is as useful when
      -- everybody came as when they did not.
      perform queue_notification(
        v_e.id, null, v_e.organizer_email, 'registration_roll_call',
        jsonb_build_object(
          'registered', (select count(*) from invitees
                         where exchange_id = v_e.id
                           and status = 'Registered'),
          'invited', (select count(*) from invitees
                      where exchange_id = v_e.id and not is_organizer)
        ));

      -- Participants only hear about it when there is something to
      -- do. Telling people restrictions have opened, in an exchange
      -- whose dates leave no window, is the same promise the
      -- registration screens were changed to stop making.
      if restriction_window_days(v_e.id) >= 2 then
        for v_i in
          select * from invitees
          where exchange_id = v_e.id and status = 'Registered'
        loop
          select count(*) into v_before from notifications
          where exchange_id = v_e.id and kind = 'registration_closed';

          perform queue_notification(
            v_e.id, v_i.id, v_i.email, 'registration_closed',
            jsonb_build_object(
              'people', (select count(*) from invitees
                         where exchange_id = v_e.id
                           and status = 'Registered')));

          if (select count(*) from notifications
              where exchange_id = v_e.id
                and kind = 'registration_closed') > v_before then
            v_closed := v_closed + 1;
          end if;
        end loop;
      end if;
    end if;

    -- ----------------------------------------------------------------
    -- Two days before the draw: last chance to change anything
    -- ----------------------------------------------------------------
    if v_e.remind_before_draw_date
       and local_morning_passed(v_e.id, v_e.draw_date - 2)
    then
      for v_i in
        select * from invitees
        where exchange_id = v_e.id and status = 'Registered'
      loop
        select count(*) into v_before from notifications
        where exchange_id = v_e.id and kind = 'draw_reminder';

        perform queue_notification(
          v_e.id, v_i.id, v_i.email, 'draw_reminder');

        if (select count(*) from notifications
            where exchange_id = v_e.id
              and kind = 'draw_reminder') > v_before then
          v_draw_reminders := v_draw_reminders + 1;
        end if;
      end loop;
    end if;
  end loop;

  -- ------------------------------------------------------------------
  -- Two days before the event, to everybody still in the draw
  --
  -- Its own loop over its own exchanges, because the one above walks
  -- only exchanges that have not drawn yet. This is the reminder that
  -- happens after the draw, which is the whole reason it exists: the
  -- gift still has to be bought, and the wishlist it should be bought
  -- from may have been added to since the names went out.
  --
  -- Somebody taken out by a repair is back to 'Invited' and drops out
  -- of this by itself.
  --
  -- `event_date is not null` is a filter, not a guard: a null date
  -- makes local_morning_passed return null below, so nothing would
  -- queue either way, and no test can make the clause fail. It stays
  -- because without it every cron run walks every drawn exchange
  -- that has ever existed, and their invitees, forever.
  -- ------------------------------------------------------------------
  for v_e in
    select * from exchanges
    where drawn_at is not null
      and event_date is not null
  loop
    -- The shopping nudge is the organizer's to switch off. The
    -- question below it is not the same thing and is not switched
    -- off with it, so the toggle moved in here from the WHERE.
    if v_e.remind_before_event_date
       and local_morning_passed(v_e.id, v_e.event_date - 2) then
      for v_i in
        select * from invitees
        where exchange_id = v_e.id and status = 'Registered'
      loop
        select count(*) into v_before from notifications
        where exchange_id = v_e.id and kind = 'event_reminder';

        perform queue_notification(
          v_e.id, v_i.id, v_i.email, 'event_reminder');

        if (select count(*) from notifications
            where exchange_id = v_e.id
              and kind = 'event_reminder') > v_before then
          v_event_reminders := v_event_reminders + 1;
        end if;
      end loop;
    end if;

    -- ----------------------------------------------------------------
    -- The morning after the event, ask each giver whether we may say
    -- it was them
    --
    -- After, not on the day. Asking somebody before they have handed
    -- the thing over would spoil exactly the moment this is meant to
    -- help with, and in a room that moment still happens by itself.
    --
    -- Not gated on remind_before_event_date: that switch is about
    -- nudging people to go shopping, and this is a different question
    -- asked of a different person.
    -- ----------------------------------------------------------------
    if local_morning_passed(v_e.id, v_e.event_date + 1) then
      for v_i in
        select i.*
        from invitees i
        join assignments a
          on a.exchange_id = v_e.id and a.giver_id = i.id
        where i.exchange_id = v_e.id
          -- Nobody who already said yes is asked at all. Consent is
          -- matched against the pairing as it stands, so a repair's
          -- rewire puts that giver back in this list - which is
          -- right: they agreed to be named to somebody else.
          and not exists (
            select 1 from reveals r
            where r.exchange_id = a.exchange_id
              and r.giver_id = a.giver_id
              and r.receiver_id = a.receiver_id
          )
      loop
        select count(*) into v_before from notifications
        where exchange_id = v_e.id and kind = 'reveal_prompt';

        perform queue_notification(
          v_e.id, v_i.id, v_i.email, 'reveal_prompt');

        if (select count(*) from notifications
            where exchange_id = v_e.id
              and kind = 'reveal_prompt') > v_before then
          v_reveal_prompts := v_reveal_prompts + 1;
        end if;
      end loop;
    end if;
  end loop;

  -- ------------------------------------------------------------------
  -- Messages, which are not on anybody's calendar
  --
  -- No nine-in-the-morning rule: somebody is waiting for an answer,
  -- and an hour is already the delay. The hour is deliberate, though -
  -- a notification arriving seconds after the other person put their
  -- phone down would tell a receiver who their giver is.
  -- ------------------------------------------------------------------
  for v_m in select * from pending_message_notifications()
  loop
    declare
      v_recipient uuid;
    begin
      select id into v_recipient from invitees
      where exchange_id = v_m.exchange_id and lower(email) = lower(v_m.to_email);

      -- Marked notified either way. The message has been accounted
      -- for; whether it earns an email of its own depends on whether
      -- one is already on its way, and a second "you have a message"
      -- sitting behind the first tells them nothing new.
      perform mark_notified(array[v_m.message_id]);

      if not exists (
        select 1 from notifications
        where exchange_id = v_m.exchange_id
          and invitee_id = v_recipient
          and kind = 'message_waiting'
          and sent_at is null
      ) then
        perform queue_notification(
          v_m.exchange_id, v_recipient, v_m.to_email, 'message_waiting');

        v_messages := v_messages + 1;
      end if;
    end;
  end loop;

  return jsonb_build_object(
    'registrationReminders', v_reminders,
    'registrationClosed', v_closed,
    'drawReminders', v_draw_reminders,
    'eventReminders', v_event_reminders,
    'revealPrompts', v_reveal_prompts,
    'messages', v_messages
  );
end;
$$;
