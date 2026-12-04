-- The reminder that fires after the draw.
--
-- Every other reminder is about a deadline and runs while the
-- exchange is still open. This one runs on a drawn exchange, which is
-- a loop the queue did not previously have, so what it does and does
-- not pick up is worth stating.
--
-- The events here are a day out rather than the two days the reminder
-- actually keys on, and deliberately. Two days out makes the trigger
-- 9am today in the exchange's own time zone, so the suite would pass
-- or fail depending on what time of day it ran. A day out puts the
-- trigger firmly in yesterday. Do not tidy this back to + 2.

\set ON_ERROR_STOP on

create or replace function assert(p_label text, p_condition boolean)
returns void
language plpgsql
as $$
begin
  if p_condition then
    raise notice 'PASS  %', p_label;
  else
    raise exception 'FAIL  %', p_label;
  end if;
end;
$$;

do $$
declare
  v_made jsonb;
  v_id uuid;
  v_rowan uuid;
  v_theo uuid;
  v_counts jsonb;
begin
  v_made := create_exchange(jsonb_build_object(
    'name', 'Shipped swap',
    'registrationDeadline', (current_date - 20)::text,
    'drawDate', (current_date - 10)::text,
    'eventDate', (current_date + 1)::text,
    'timeZone', 'America/New_York',
    'remindBeforeEventDate', true,
    'organizer', jsonb_build_object(
      'name', 'Thea Brandt', 'email', 'thea@example.com',
      'participating', false),
    'invitees', jsonb_build_array(
      jsonb_build_object('name', 'Rowan Hale', 'email', 'rowan@example.com'),
      jsonb_build_object('name', 'Theo Ilunga', 'email', 'theo@example.com'))
  ));
  v_id := (v_made ->> 'exchangeId')::uuid;

  select id into v_rowan from invitees
  where exchange_id = v_id and email = 'rowan@example.com';
  select id into v_theo from invitees
  where exchange_id = v_id and email = 'theo@example.com';

  update invitees set status = 'Registered', registered_at = now()
  where exchange_id = v_id;

  insert into assignments (exchange_id, giver_id, receiver_id)
  values (v_id, v_rowan, v_theo), (v_id, v_theo, v_rowan);
  update exchanges set drawn_at = now() where id = v_id;

  -- ------------------------------------------------------------------
  -- Two days out, it goes
  -- ------------------------------------------------------------------

  v_counts := queue_due_notifications();

  perform assert('the queue reports what it sent',
    (v_counts ->> 'eventReminders')::int = 2);
  perform assert('both people in the draw are reminded',
    (select count(*) from notifications
     where exchange_id = v_id and kind = 'event_reminder') = 2);
  perform assert('and the organizer, who is not in it, is not',
    not exists (select 1 from notifications
                where exchange_id = v_id and kind = 'event_reminder'
                  and invitee_id is null));

  -- Running again changes nothing: the once-index holds it.
  v_counts := queue_due_notifications();
  perform assert('a second run sends nothing twice',
    (v_counts ->> 'eventReminders')::int = 0
    and (select count(*) from notifications
         where exchange_id = v_id and kind = 'event_reminder') = 2);

  -- ------------------------------------------------------------------
  -- And the outbox hands the date to the template
  -- ------------------------------------------------------------------

  perform assert('the claimed row carries the event date',
    exists (
      select 1 from jsonb_array_elements(claim_notifications(50)) c
      where c.value ->> 'kind' = 'event_reminder'
        and (c.value ->> 'eventDate')::date = current_date + 1));

  -- ------------------------------------------------------------------
  -- Four ways it must stay quiet
  -- ------------------------------------------------------------------

  -- Too early.
  v_made := create_exchange(jsonb_build_object(
    'name', 'Still weeks away', 'registrationDeadline', (current_date - 20)::text,
    'drawDate', (current_date - 10)::text, 'eventDate', (current_date + 30)::text,
    'timeZone', 'America/New_York', 'remindBeforeEventDate', true,
    'organizer', jsonb_build_object('name', 'Thea Brandt',
      'email', 'thea2@example.com', 'participating', false),
    'invitees', jsonb_build_array(
      jsonb_build_object('name', 'Rowan Hale', 'email', 'r2@example.com'))));
  v_id := (v_made ->> 'exchangeId')::uuid;
  update invitees set status = 'Registered' where exchange_id = v_id;
  update exchanges set drawn_at = now() where id = v_id;
  perform queue_due_notifications();
  perform assert('an event a month out is not reminded about yet',
    not exists (select 1 from notifications
                where exchange_id = v_id and kind = 'event_reminder'));

  -- No event date at all.
  v_made := create_exchange(jsonb_build_object(
    'name', 'No party', 'registrationDeadline', (current_date - 20)::text,
    'drawDate', (current_date - 10)::text,
    'timeZone', 'America/New_York', 'remindBeforeEventDate', true,
    'organizer', jsonb_build_object('name', 'Thea Brandt',
      'email', 'thea3@example.com', 'participating', false),
    'invitees', jsonb_build_array(
      jsonb_build_object('name', 'Rowan Hale', 'email', 'r3@example.com'))));
  v_id := (v_made ->> 'exchangeId')::uuid;
  update invitees set status = 'Registered' where exchange_id = v_id;
  update exchanges set drawn_at = now() where id = v_id;
  perform queue_due_notifications();
  perform assert('an exchange with no event date is left alone',
    not exists (select 1 from notifications
                where exchange_id = v_id and kind = 'event_reminder'));

  -- Switched off by the organizer.
  v_made := create_exchange(jsonb_build_object(
    'name', 'No nudges', 'registrationDeadline', (current_date - 20)::text,
    'drawDate', (current_date - 10)::text, 'eventDate', (current_date + 1)::text,
    'timeZone', 'America/New_York', 'remindBeforeEventDate', false,
    'organizer', jsonb_build_object('name', 'Thea Brandt',
      'email', 'thea4@example.com', 'participating', false),
    'invitees', jsonb_build_array(
      jsonb_build_object('name', 'Rowan Hale', 'email', 'r4@example.com'))));
  v_id := (v_made ->> 'exchangeId')::uuid;
  update invitees set status = 'Registered' where exchange_id = v_id;
  update exchanges set drawn_at = now() where id = v_id;
  perform queue_due_notifications();
  perform assert('an organizer who turned it off gets no reminders sent',
    not exists (select 1 from notifications
                where exchange_id = v_id and kind = 'event_reminder'));

  -- Somebody a repair took out, and somebody who opted out of nudges.
  v_made := create_exchange(jsonb_build_object(
    'name', 'One left, one opted out',
    'registrationDeadline', (current_date - 20)::text,
    'drawDate', (current_date - 10)::text, 'eventDate', (current_date + 1)::text,
    'timeZone', 'America/New_York', 'remindBeforeEventDate', true,
    'organizer', jsonb_build_object('name', 'Thea Brandt',
      'email', 'thea5@example.com', 'participating', false),
    'invitees', jsonb_build_array(
      jsonb_build_object('name', 'Rowan Hale', 'email', 'r5@example.com'),
      jsonb_build_object('name', 'Marisol Vega', 'email', 'm5@example.com'),
      jsonb_build_object('name', 'Theo Ilunga', 'email', 't5@example.com'))));
  v_id := (v_made ->> 'exchangeId')::uuid;
  update invitees set status = 'Registered' where exchange_id = v_id;
  update exchanges set drawn_at = now() where id = v_id;

  -- Rowan is out, the way a repair leaves somebody.
  update invitees set status = 'Invited'
  where exchange_id = v_id and email = 'r5@example.com';
  -- Marisol stopped the nudges.
  update invitees set unsubscribed_at = now()
  where exchange_id = v_id and email = 'm5@example.com';

  perform queue_due_notifications();

  perform assert('somebody a repair took out is not reminded',
    not exists (select 1 from notifications n
                join invitees i on i.id = n.invitee_id
                where n.exchange_id = v_id and n.kind = 'event_reminder'
                  and i.email = 'r5@example.com'));
  perform assert('and neither is somebody who turned the nudges off',
    not exists (select 1 from notifications n
                join invitees i on i.id = n.invitee_id
                where n.exchange_id = v_id and n.kind = 'event_reminder'
                  and i.email = 'm5@example.com'));
  perform assert('while the one person left in it still hears',
    exists (select 1 from notifications n
            join invitees i on i.id = n.invitee_id
            where n.exchange_id = v_id and n.kind = 'event_reminder'
              and i.email = 't5@example.com'));

  -- ------------------------------------------------------------------
  -- An exchange that has already drawn can still switch it on
  --
  -- The column defaults off so exchanges predating the event date do
  -- not start emailing about events they never had. update_exchange
  -- refuses everything post-draw, so without its own setter the flag
  -- was unreachable on exactly the exchanges most likely to want it.
  -- ------------------------------------------------------------------

  declare
    v_tok text;
  begin
    v_made := create_exchange(jsonb_build_object(
      'name', 'Drawn, then dated',
      'registrationDeadline', (current_date - 20)::text,
      'drawDate', (current_date - 10)::text,
      'timeZone', 'America/New_York',
      'organizer', jsonb_build_object('name', 'Thea Brandt',
        'email', 'thea6@example.com', 'participating', false),
      'invitees', jsonb_build_array(
        jsonb_build_object('name', 'Rowan Hale', 'email', 'r6@example.com'),
        jsonb_build_object('name', 'Theo Ilunga', 'email', 't6@example.com'))));
    v_id := (v_made ->> 'exchangeId')::uuid;
    v_tok := v_made ->> 'organizerToken';
    update invitees set status = 'Registered' where exchange_id = v_id;
    select id into v_rowan from invitees
    where exchange_id = v_id and email = 'r6@example.com';
    select id into v_theo from invitees
    where exchange_id = v_id and email = 't6@example.com';
    insert into assignments (exchange_id, giver_id, receiver_id)
    values (v_id, v_rowan, v_theo), (v_id, v_theo, v_rowan);
    update exchanges set drawn_at = now() where id = v_id;

    perform assert('an exchange made without an event date has the nudge off',
      not (select remind_before_event_date from exchanges where id = v_id));

    -- Setting a date for the first time turns it on, so the common
    -- path is one action rather than two.
    perform set_event_date(v_tok, current_date + 1);

    perform assert('and setting a date for the first time turns it on',
      (select remind_before_event_date from exchanges where id = v_id));

    perform queue_due_notifications();
    perform assert('so the reminder actually goes out',
      (select count(*) from notifications
       where exchange_id = v_id and kind = 'event_reminder') = 2);

    -- And an organizer who does not want it can say so.
    perform set_event_reminder(v_tok, false);
    perform assert('switching it off sticks',
      not (select remind_before_event_date from exchanges where id = v_id));
    perform assert('and takes back what had not been sent',
      not exists (select 1 from notifications
                  where exchange_id = v_id and kind = 'event_reminder'
                    and sent_at is null));

    -- Moving the date again must not quietly re-enable it.
    perform set_event_date(v_tok, current_date + 2);
    perform assert('and a later date change does not override that no',
      not (select remind_before_event_date from exchanges where id = v_id));

    perform set_event_reminder(v_tok, true);
    perform assert('turning it back on works too',
      (select remind_before_event_date from exchanges where id = v_id));
  end;

  raise notice 'event_reminder: all assertions passed';
end;
$$;
