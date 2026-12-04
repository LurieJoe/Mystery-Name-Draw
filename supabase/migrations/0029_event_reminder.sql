-- 0029_event_reminder.sql
--
-- "The exchange is on Saturday. Have you bought the thing?"
--
-- The third reminder, and the only one that fires after the draw.
-- Registration and draw reminders are about not missing a deadline;
-- this one is about the gift itself, and about the wishlist, which
-- people keep adding to after the draw - 0025 made sure they can.
-- The person buying for them has no reason to look again unless
-- something tells them to.
--
-- Two days out, from the exchange's own time zone, like the others.
-- It respects an unsubscribe, like the others: it is a nudge, not one
-- of the two emails somebody actually signed up for.

alter table notifications
  drop constraint notifications_kind_check;

alter table notifications
  add constraint notifications_kind_check check (kind in (
    'invitation',
    'invitations_sent',
    'registration_reminder',
    'registration_closed',
    'draw_reminder',
    'draw_result',
    'draw_complete',
    'draw_failed',
    'message_waiting',
    'registration_roll_call',
    'match_changed',
    'dropout_repaired',
    'event_reminder'
  ));

-- --------------------------------------------------------------------
-- The outbox has to hand the event date to the template
-- --------------------------------------------------------------------

create or replace function claim_notifications(p_limit int default 50)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_row record;
  v_token text;
  v_out jsonb := '[]'::jsonb;
begin
  for v_row in
    with ready as (
      select n.id
      from notifications n
      where n.sent_at is null
        and n.send_after <= now()
        and n.attempts < notification_max_attempts()
        and (n.claimed_at is null
             or n.claimed_at < now() - notification_claim_timeout())
      order by n.send_after
      limit p_limit
      for update skip locked
    ),
    claimed as (
      update notifications n
      set claimed_at = now(),
          attempts = n.attempts + 1
      from ready
      where n.id = ready.id
      returning n.*
    )
    select c.*, e.name as exchange_name, e.organizer_name,
           e.draw_date, e.registration_deadline, e.event_date,
           i.name as invitee_name
    from claimed c
    join exchanges e on e.id = c.exchange_id
    left join invitees i on i.id = c.invitee_id
  loop
    v_token := new_token();

    if v_row.invitee_id is not null then
      insert into invitee_tokens (token_hash, invitee_id, purpose, expires_at)
      values (token_hash(v_token), v_row.invitee_id, 'email_link',
              link_expiry(v_row.exchange_id));
    else
      insert into exchange_tokens (token_hash, exchange_id, purpose, expires_at)
      values (token_hash(v_token), v_row.exchange_id, 'email_link',
              link_expiry(v_row.exchange_id));
    end if;

    v_out := v_out || jsonb_build_object(
      'id', v_row.id,
      'exchangeId', v_row.exchange_id,
      'kind', v_row.kind,
      'to', v_row.to_email,
      -- Null for the organizer, whose name is on the exchange.
      'name', coalesce(v_row.invitee_name, v_row.organizer_name),
      'exchangeName', v_row.exchange_name,
      'organizerName', v_row.organizer_name,
      'drawDate', v_row.draw_date,
      'eventDate', v_row.event_date,
      'registrationDeadline', v_row.registration_deadline,
      'forOrganizer', v_row.invitee_id is null,
      'token', v_token,
      'context', v_row.context,
      'attempt', v_row.attempts
    );
  end loop;

  return v_out;
end;
$$;

-- --------------------------------------------------------------------
-- And the queue needs a loop that looks at drawn exchanges
-- --------------------------------------------------------------------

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
           * Never overtake the invitation.
           *
           * A reminder is a second word to somebody who has had a
           * first. When an invitation is still sitting in the queue,
           * or has failed and is waiting to be retried, "last call"
           * would be the first thing they ever hear from us - and it
           * happened: four sends were refused for going too fast, and
           * one person was asked to hurry up and register for an
           * exchange they had never been told about.
           *
           * Somebody the organizer invited by their own means has no
           * invitation row at all, so this does not hold them back.
           */
          and not exists (
            select 1 from notifications n
            where n.invitee_id = invitees.id
              and n.kind = 'invitation'
              and n.sent_at is null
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
      and remind_before_event_date
  loop
    if local_morning_passed(v_e.id, v_e.event_date - 2) then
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
    'messages', v_messages
  );
end;
$$;
