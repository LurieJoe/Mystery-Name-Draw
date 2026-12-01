-- Messaging, reached the way real people reach it.
--
-- messaging.sql tests with the tokens create_exchange hands back.
-- Nobody outside this test suite ever holds one of those: every link
-- we email carries an email_link token from invitee_tokens instead.
-- That gap hid a bug that made messaging invisible to everybody, so
-- this file walks the same ground over the token people actually use.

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
  v_marisol uuid;
  v_rowan uuid;
  v_theo uuid;
  -- What create_exchange hands back: the kind the other tests use.
  v_marisol_direct text;
  -- What an email actually carries.
  v_marisol_email text := new_token();
  v_rowan_email text := new_token();
  v_thread jsonb;
begin
  v_created := create_exchange(jsonb_build_object(
    'name', 'Studio swap',
    'registrationDeadline', (current_date + 7)::text,
    'drawDate', (current_date + 21)::text,
    'timeZone', 'America/New_York',
    'organizer', jsonb_build_object(
      'name', 'Thea Brandt', 'email', 'thea@example.com',
      'participating', false),
    'invitees', jsonb_build_array(
      jsonb_build_object('name', 'Marisol Vega', 'email', 'marisol@example.com'),
      jsonb_build_object('name', 'Rowan Hale', 'email', 'rowan@example.com'),
      jsonb_build_object('name', 'Theo Ilunga', 'email', 'theo@example.com'))
  ));

  v_exchange_id := (v_created ->> 'exchangeId')::uuid;

  select (value ->> 'id')::uuid, value ->> 'token'
    into v_marisol, v_marisol_direct
  from jsonb_array_elements(v_created -> 'invitees')
  where value ->> 'email' = 'marisol@example.com';

  select (value ->> 'id')::uuid into v_rowan
  from jsonb_array_elements(v_created -> 'invitees')
  where value ->> 'email' = 'rowan@example.com';

  select (value ->> 'id')::uuid into v_theo
  from jsonb_array_elements(v_created -> 'invitees')
  where value ->> 'email' = 'theo@example.com';

  -- The links two of our emails would carry, minted the way the
  -- outbox mints them.
  insert into invitee_tokens (token_hash, invitee_id, purpose, expires_at)
  values (token_hash(v_marisol_email), v_marisol, 'email_link',
          now() + interval '30 days'),
         (token_hash(v_rowan_email), v_rowan, 'email_link',
          now() + interval '30 days');

  -- Marisol draws Rowan, Rowan draws Theo, Theo draws Marisol.
  insert into assignments (exchange_id, giver_id, receiver_id)
  values (v_exchange_id, v_marisol, v_rowan),
         (v_exchange_id, v_rowan, v_theo),
         (v_exchange_id, v_theo, v_marisol);
  update exchanges set drawn_at = now() where id = v_exchange_id;

  -- ------------------------------------------------------------------
  -- The email link has to open the threads
  -- ------------------------------------------------------------------

  perform assert('an email link opens the thread with the person you drew',
    (my_thread(v_marisol_email, 'giver') ->> 'available')::boolean);

  perform assert('and the thread with whoever drew you',
    (my_thread(v_marisol_email, 'receiver') ->> 'available')::boolean);

  -- The same answer as the token the tests have always used, or the
  -- two kinds of link are not really the same page.
  perform assert('an email link and a registration link agree',
    my_thread(v_marisol_email, 'giver') ->> 'withLabel'
      = my_thread(v_marisol_direct, 'giver') ->> 'withLabel');

  v_thread := my_thread(v_marisol_email, 'giver');
  perform assert('a giver reaching it by email is still told who they drew',
    v_thread ->> 'withName' = 'Rowan Hale');

  v_thread := my_thread(v_marisol_email, 'receiver');
  perform assert('and a receiver reaching it by email still is not',
    v_thread ->> 'withName' is null);
  perform assert('and nothing in it names the person who drew them',
    v_thread::text not like '%Theo%'
    and v_thread::text not like '%' || v_theo::text || '%');

  -- ------------------------------------------------------------------
  -- And sending has to work from it
  -- ------------------------------------------------------------------

  perform send_message(v_marisol_email, 'giver',
    'Sent from the link in my email.');

  v_thread := my_thread(v_marisol_direct, 'giver');
  perform assert('a message sent from an email link lands in the thread',
    v_thread -> 'messages' -> 0 ->> 'body'
      = 'Sent from the link in my email.');

  -- Rowan is the receiver of that thread, and reads it by email too.
  v_thread := my_thread(v_rowan_email, 'receiver');
  perform assert('and the other end reads it by email as well',
    v_thread -> 'messages' -> 0 ->> 'body'
      = 'Sent from the link in my email.');
  perform assert('attributed to a giver nobody can name',
    v_thread -> 'messages' -> 0 ->> 'fromLabel' = 'Your Giver');

  perform send_message(v_rowan_email, 'receiver', 'Got it, thank you.');
  perform assert('and a reply from an email link is accepted',
    jsonb_array_length(my_thread(v_marisol_email, 'giver') -> 'messages') = 2);

  -- ------------------------------------------------------------------
  -- An expired link opens nothing, the same as everywhere else
  -- ------------------------------------------------------------------

  update invitee_tokens set expires_at = now() - interval '1 day'
  where invitee_id = v_marisol;

  -- An expired link does not report an empty thread, it refuses the
  -- link outright - the same answer every other function gives it,
  -- because they all resolve through invitee_for_token, which honors
  -- the expiry. The page does not open at all, so there is no screen
  -- for an unavailable thread to appear on.
  begin
    perform my_thread(v_marisol_email, 'giver');
    perform assert('an expired email link opens no thread', false);
  exception when no_data_found then
    perform assert('an expired email link opens no thread', true);
  end;

  begin
    perform send_message(v_marisol_email, 'giver', 'Still here?');
    perform assert('and cannot send', false);
  exception when check_violation or no_data_found then
    perform assert('and cannot send', true);
  end;

  raise notice 'messaging_email_links: all assertions passed';
end;
$$;
