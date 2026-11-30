-- Changing your own wishlist after registration has closed.
--
-- Registration closes three ways: the deadline passes, the organizer
-- closes it, or the draw runs. All three used to take the Save button
-- on a registered person's own page down with them, which is the one
-- moment they most want it: their giver has just been told to go and
-- read the wishlist.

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
  v_exchange_id uuid;
  v_organizer_token text;
  v_rowan_token text;
  v_marisol_token text;
  v_view jsonb;
  v_registered_at timestamptz;
begin
  v_created := create_exchange(jsonb_build_object(
    'name', 'Kitchen table draw',
    'giftBudget', '40',
    'currency', 'USD',
    'registrationDeadline', (current_date + 7)::text,
    'drawDate', (current_date + 21)::text,
    'timeZone', 'America/New_York',
    'remindBeforeRegistrationDeadline', true,
    'organizer', jsonb_build_object(
      'name', 'Thea Brandt', 'email', 'thea@example.com',
      'participating', false),
    'invitees', jsonb_build_array(
      jsonb_build_object('name', 'Rowan Hale', 'email', 'rowan@example.com'),
      jsonb_build_object('name', 'Marisol Vega', 'email', 'marisol@example.com'))
  ));

  v_exchange_id := (v_created ->> 'exchangeId')::uuid;
  v_organizer_token := v_created ->> 'organizerToken';

  select value ->> 'token' into v_rowan_token
  from jsonb_array_elements(v_created -> 'invitees')
  where value ->> 'email' = 'rowan@example.com';

  select value ->> 'token' into v_marisol_token
  from jsonb_array_elements(v_created -> 'invitees')
  where value ->> 'email' = 'marisol@example.com';

  -- Rowan registers while the door is open. Marisol never does, and
  -- is the control: nothing here may let her in late.
  perform register_participant(v_rowan_token, 'Rowan Hale',
    'A kettle', 'Nothing scented');

  select registered_at into v_registered_at
  from invitees where exchange_id = v_exchange_id
    and email = 'rowan@example.com';

  -- ------------------------------------------------------------------
  -- 1. The organizer closes registration early
  -- ------------------------------------------------------------------

  perform set_registration_open(v_organizer_token, false);
  perform assert('the organizer can close registration',
    not registration_is_open(v_exchange_id));

  v_view := register_participant(v_rowan_token, 'Rowan Hale',
    'A kettle, and a nice mug', 'Nothing scented');
  perform assert('a registered person can still edit once it is closed',
    v_view -> 'me' ->> 'wishlist' = 'A kettle, and a nice mug');

  begin
    perform register_participant(v_marisol_token, 'Marisol Vega',
      'Anything at all', null);
    perform assert('a closed exchange still refuses a late registration',
      false);
  exception when check_violation then
    perform assert('a closed exchange still refuses a late registration',
      true);
  end;

  perform assert('and the refused person is still not in the draw',
    (select status from invitees
     where exchange_id = v_exchange_id
       and email = 'marisol@example.com') <> 'Registered');

  -- ------------------------------------------------------------------
  -- 2. The deadline passes
  -- ------------------------------------------------------------------

  perform set_registration_open(v_organizer_token, true);
  update exchanges set registration_deadline = current_date - 1
  where id = v_exchange_id;

  perform assert('a passed deadline closes registration',
    not registration_is_open(v_exchange_id));

  v_view := register_participant(v_rowan_token, 'Rowan Hale',
    'Just the kettle', 'Nothing scented');
  perform assert('a registered person can edit after the deadline',
    v_view -> 'me' ->> 'wishlist' = 'Just the kettle');

  -- ------------------------------------------------------------------
  -- 3. The draw has run
  -- ------------------------------------------------------------------

  update exchanges set drawn_at = now() where id = v_exchange_id;

  perform assert('the draw closes registration too',
    not registration_is_open(v_exchange_id));

  v_view := register_participant(v_rowan_token, 'Rowan Hale',
    'One more thing: thick socks', 'Nothing scented, and no candles');
  perform assert('a registered person can edit after the draw',
    v_view -> 'me' ->> 'wishlist' = 'One more thing: thick socks');
  perform assert('preferences come along with it',
    v_view -> 'me' ->> 'preferences' = 'Nothing scented, and no candles');

  -- Editing is not re-registering. Their standing and the moment they
  -- joined both have to survive it, or the draw and the reminders
  -- start reading a different exchange than the one that ran.
  perform assert('editing leaves them registered',
    (select status from invitees
     where exchange_id = v_exchange_id
       and email = 'rowan@example.com') = 'Registered');
  perform assert('editing does not restamp when they registered',
    (select registered_at from invitees
     where exchange_id = v_exchange_id
       and email = 'rowan@example.com') = v_registered_at);

  -- And the door stays shut behind them even now.
  begin
    perform register_participant(v_marisol_token, 'Marisol Vega',
      'Anything at all', null);
    perform assert('a drawn exchange still refuses a late registration',
      false);
  exception when check_violation then
    perform assert('a drawn exchange still refuses a late registration',
      true);
  end;

  raise notice 'wishlist_forever: all assertions passed';
end;
$$;
