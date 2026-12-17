-- A reminder must never be the first thing somebody hears from us.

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
  v_created jsonb;
  v_id uuid;
  v_token text;
  v_waiting uuid;
  v_delivered uuid;
  v_manual uuid;
  v_reminders int;
begin
  -- Deadline two days out, which is when the reminder becomes due.
  v_created := create_exchange(jsonb_build_object(
    'name', 'Reminder ordering',
    'registrationDeadline', (current_date + 2)::text,
    'drawDate', (current_date + 9)::text,
    'timeZone', 'UTC',
    'remindBeforeRegistrationDeadline', true,
    'organizer', jsonb_build_object(
      'name', 'Dana', 'email', 'dana@example.com', 'participating', false),
    'invitees', jsonb_build_array(
      jsonb_build_object('name', 'Waiting', 'email', 'waiting@example.com'),
      jsonb_build_object('name', 'Delivered', 'email', 'delivered@example.com'),
      jsonb_build_object('name', 'Manual', 'email', 'manual@example.com'))
  ));

  v_id := (v_created ->> 'exchangeId')::uuid;
  v_token := v_created ->> 'organizerToken';

  select id into v_waiting from invitees
  where exchange_id = v_id and email = 'waiting@example.com';
  select id into v_delivered from invitees
  where exchange_id = v_id and email = 'delivered@example.com';
  select id into v_manual from invitees
  where exchange_id = v_id and email = 'manual@example.com';

  perform send_invitations(v_token);

  -- One got through; one is still sitting in the queue, which is what
  -- a refused send looks like until it is retried. The third has no
  -- invitation row at all - the shape of somebody the organizer
  -- added to the list and never sent anything to, and the shape of
  -- every invitee in an exchange created by accident.
  update notifications set sent_at = now()
  where invitee_id = v_delivered and kind = 'invitation';

  delete from notifications
  where invitee_id = v_manual and kind = 'invitation';

  update invitees set status = 'Invite Pending' where id = v_manual;

  -- Nine in the morning, local to the exchange, has to have passed.
  perform queue_due_notifications();

  select count(*) into v_reminders from notifications
  where exchange_id = v_id and kind = 'registration_reminder';

  perform assert('the person whose invitation is still queued is left alone',
    not exists (select 1 from notifications
                where invitee_id = v_waiting
                  and kind = 'registration_reminder'));

  perform assert('the person whose invitation went gets their reminder',
    exists (select 1 from notifications
            where invitee_id = v_delivered
              and kind = 'registration_reminder'));

  /*
   * This used to assert the opposite, and the opposite was the bug.
   *
   * "No invitation pending" is true for two very different people:
   * one whose invitation has arrived, and one who was never sent
   * anything. Letting the second through meant "last call, you
   * aren't in yet" could be the first words the app ever said to
   * somebody - which is exactly what happened on 17 December 2026,
   * when three duplicate exchanges nobody had invited from reached
   * their deadline minus two and chased five real people about
   * exchanges they had never heard of.
   *
   * An organizer who invites people their own way and wants them
   * chased has a button for it.
   */
  perform assert('somebody who was never sent an invitation is not chased',
    not exists (select 1 from notifications
                where invitee_id = v_manual
                  and kind = 'registration_reminder'));

  perform assert('which is one reminder, not two or three',
    v_reminders = 1);

  -- Once the invitation finally goes, the reminder follows.
  update notifications set sent_at = now()
  where invitee_id = v_waiting and kind = 'invitation';

  perform queue_due_notifications();

  perform assert('the held reminder goes out once the invitation has',
    exists (select 1 from notifications
            where invitee_id = v_waiting
              and kind = 'registration_reminder'));

  -- ------------------------------------------------------------------
  -- An exchange nobody ever invited from chases nobody at all
  --
  -- The 17 December shape, in miniature: an exchange that exists,
  -- has people on its list, has reached deadline minus two, and has
  -- never sent a single invitation. Every name on it is a person who
  -- does not know it exists.
  -- ------------------------------------------------------------------

  declare
    v_quiet jsonb;
    v_quiet_id uuid;
  begin
    v_quiet := create_exchange(jsonb_build_object(
      'name', 'Never invited from',
      'registrationDeadline', (current_date + 2)::text,
      'drawDate', (current_date + 9)::text,
      'timeZone', 'UTC',
      'remindBeforeRegistrationDeadline', true,
      'organizer', jsonb_build_object(
        'name', 'Thea Brandt', 'email', 'thea@example.com',
        'participating', false),
      'invitees', jsonb_build_array(
        jsonb_build_object('name', 'Marisol Vega', 'email', 'mv@example.com'),
        jsonb_build_object('name', 'Rowan Hale', 'email', 'rh@example.com'))
    ));
    v_quiet_id := (v_quiet ->> 'exchangeId')::uuid;

    perform queue_due_notifications();

    perform assert('an exchange that never invited anybody reminds nobody',
      not exists (select 1 from notifications
                  where exchange_id = v_quiet_id
                    and kind = 'registration_reminder'));

    -- And once it does invite them, it behaves normally again.
    perform send_invitations(v_quiet ->> 'organizerToken');
    update notifications set sent_at = now()
    where exchange_id = v_quiet_id and kind = 'invitation';

    perform queue_due_notifications();

    perform assert('and reminds them once it has',
      (select count(*) from notifications
       where exchange_id = v_quiet_id
         and kind = 'registration_reminder') = 2);
  end;

  raise notice '';
  raise notice 'All reminder ordering checks passed.';
end;
$$;
