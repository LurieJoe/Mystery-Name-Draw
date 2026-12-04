-- 0030_reveal.sql
--
-- "Who bought me this?"
--
-- In a room, the reveal happens by itself: you hand somebody their
-- present and they can see it was you. Shipped, or over a video call,
-- or in a club with members in four countries, that moment never
-- arrives. The receiver ends up asking the organizer, and until now
-- the organizer had no way to answer and no business knowing.
--
-- So the reveal goes where the question is: on the receiver's own
-- page. The organizer is never told anything, and organizer_view is
-- untouched by this migration - that is not an oversight.
--
-- The giver decides. Automatic disclosure at a date would mean the
-- app breaking somebody's anonymity without asking, and would make
-- the event date load-bearing for a secret, which is a bad job for a
-- field the organizer can edit. Making it the giver's call means the
-- date only decides when they are *asked*, so an organizer fiddling
-- with it buys nothing at all.
--
-- Consent is keyed to the exact pairing it was given for. A dropout
-- repair rewires receiver_id, which leaves any consent row pointing
-- at the receiver it was agreed for and not at the current one, so it
-- stops counting without the repair needing to know this table
-- exists. A giver who agreed to be named to one person has not
-- agreed to be named to whoever they inherit.

create table reveals (
  exchange_id uuid not null references exchanges (id) on delete cascade,

  giver_id uuid not null,

  -- Written down rather than looked up, and that is the whole trick:
  -- the row records who the giver agreed to be named *to*. Compare it
  -- against the current assignment and a rewired match no longer
  -- matches.
  receiver_id uuid not null references invitees (id) on delete cascade,

  allowed_at timestamptz not null default now(),

  primary key (exchange_id, giver_id, receiver_id),

  -- Takes the consent with the assignment when somebody leaves.
  foreign key (exchange_id, giver_id)
    references assignments (exchange_id, giver_id) on delete cascade
);

alter table reveals enable row level security;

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
    'event_reminder',
    'reveal_prompt',
    'giver_revealed'
  ));

-- --------------------------------------------------------------------
-- The giver says yes
-- --------------------------------------------------------------------

create or replace function allow_reveal(p_invitee_token text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_me uuid := invitee_for_token(p_invitee_token);
  v_a assignments;
  v_receiver invitees;
begin
  if v_me is null then
    raise exception 'No invitation for that link' using errcode = 'no_data_found';
  end if;

  select * into v_a from assignments
  where giver_id = v_me;

  if v_a.giver_id is null then
    raise exception 'There is nobody to tell yet'
      using errcode = 'check_violation';
  end if;

  select * into v_receiver from invitees where id = v_a.receiver_id;

  insert into reveals (exchange_id, giver_id, receiver_id)
  values (v_a.exchange_id, v_a.giver_id, v_a.receiver_id)
  on conflict do nothing;

  -- They asked, so they hear back. The email names nobody, like
  -- every other participant email: it says there is something to
  -- read and sends them to the page that may say it.
  perform queue_notification(
    v_a.exchange_id, v_receiver.id, v_receiver.email, 'giver_revealed');

  return jsonb_build_object('revealed', true);
end;
$$;

-- --------------------------------------------------------------------
-- The receiver asks
--
-- Through the same wall as everything else: they do not learn who
-- they are asking, and the ask is a notification to somebody the
-- caller cannot name.
-- --------------------------------------------------------------------

create or replace function request_reveal(p_invitee_token text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_me uuid := invitee_for_token(p_invitee_token);
  v_a assignments;
  v_giver invitees;
begin
  if v_me is null then
    raise exception 'No invitation for that link' using errcode = 'no_data_found';
  end if;

  select * into v_a from assignments
  where receiver_id = v_me;

  if v_a.giver_id is null then
    raise exception 'Nobody has drawn you yet'
      using errcode = 'check_violation';
  end if;

  -- Already agreed, so there is nothing to ask for.
  if exists (
    select 1 from reveals r
    where r.exchange_id = v_a.exchange_id
      and r.giver_id = v_a.giver_id
      and r.receiver_id = v_a.receiver_id
  ) then
    return jsonb_build_object('asked', false, 'revealed', true);
  end if;

  select * into v_giver from invitees where id = v_a.giver_id;

  -- The once-index holds this to one per giver per exchange, so
  -- asking twice is quietly the same as asking once, and the event
  -- date having already asked on their behalf counts.
  perform queue_notification(
    v_a.exchange_id, v_giver.id, v_giver.email, 'reveal_prompt');

  return jsonb_build_object('asked', true, 'revealed', false);
end;
$$;

-- --------------------------------------------------------------------
-- What the receiver's page shows
--
-- Four facts and no identifiers. Before consent there is no name and
-- no id in the answer at all, because a page that holds the name and
-- merely declines to draw it has already handed it over.
-- --------------------------------------------------------------------

create or replace function my_giver(p_invitee_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_me uuid := invitee_for_token(p_invitee_token);
  v_a assignments;
  v_revealed boolean;
begin
  if v_me is null then
    raise exception 'No invitation for that link' using errcode = 'no_data_found';
  end if;

  select * into v_a from assignments
  where receiver_id = v_me;

  if v_a.giver_id is null then
    -- Before the draw, and for somebody a repair has taken out.
    return jsonb_build_object(
      'revealed', false, 'canAsk', false, 'asked', false);
  end if;

  v_revealed := exists (
    select 1 from reveals r
    where r.exchange_id = v_a.exchange_id
      and r.giver_id = v_a.giver_id
      and r.receiver_id = v_a.receiver_id
  );

  return jsonb_build_object(
    'revealed', v_revealed,
    'name', case when v_revealed
                 then (select name from invitees where id = v_a.giver_id)
            end,
    'canAsk', not v_revealed,
    'asked', exists (
      select 1 from notifications n
      where n.exchange_id = v_a.exchange_id
        and n.invitee_id = v_a.giver_id
        and n.kind = 'reveal_prompt'
    )
  );
end;
$$;

revoke all on function allow_reveal(text) from public;
revoke all on function request_reveal(text) from public;
revoke all on function my_giver(text) from public;

grant execute on function allow_reveal(text) to anon;
grant execute on function request_reveal(text) to anon;
grant execute on function my_giver(text) to anon;

-- --------------------------------------------------------------------
-- And the queue asks on everybody's behalf, the morning after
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


-- --------------------------------------------------------------------
-- And the giver has to be able to see whether they already said yes
--
-- my_giver answers "who bought for me". This is the other side of the
-- same page: "have I told the person I bought for that it was me".
-- Without it the button has no state, and a giver who agreed, closed
-- the tab, and came back would be asked all over again as though
-- nothing had happened.
-- --------------------------------------------------------------------

create or replace function my_assignment(p_invitee_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_invitee_id uuid := invitee_for_token(p_invitee_token);
begin
  if v_invitee_id is null then
    raise exception 'No invitation for that link' using errcode = 'no_data_found';
  end if;

  return coalesce((
    select jsonb_build_object(
      'name', receiver.name,
      'wishlist', receiver.wishlist,
      'preferences', receiver.preferences,
      -- Matched against this pairing, like every other read of this
      -- table, so a repair's rewire puts the button back.
      'revealed', exists (
        select 1 from reveals r
        where r.exchange_id = a.exchange_id
          and r.giver_id = a.giver_id
          and r.receiver_id = a.receiver_id
      )
    )
    from assignments a
    join invitees receiver on receiver.id = a.receiver_id
    where a.giver_id = v_invitee_id
  ), jsonb_build_object('name', null));
end;
$$;
