-- Finding out who bought your gift.
--
-- The thing under test is consent, not disclosure. A name appears
-- only because the person it belongs to said it could, and the
-- agreement is pinned to the exact pairing it was given for - so a
-- dropout repair, which rewires somebody's match, must not carry an
-- old agreement onto a new person.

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
  v_tok text;
  v_p uuid[];
  v_t text[];
  v_view jsonb;
  v_counts jsonb;
begin
  -- Four people in a ring, drawn, with an event that has just passed.
  v_made := create_exchange(jsonb_build_object(
    'name', 'Shipped swap',
    'registrationDeadline', (current_date - 20)::text,
    'drawDate', (current_date - 10)::text,
    'eventDate', (current_date - 2)::text,
    'timeZone', 'America/New_York',
    'organizer', jsonb_build_object(
      'name', 'Thea Brandt', 'email', 'thea@example.com',
      'participating', false),
    'invitees', jsonb_build_array(
      jsonb_build_object('name', 'Marisol Vega', 'email', 'marisol@example.com'),
      jsonb_build_object('name', 'Rowan Hale', 'email', 'rowan@example.com'),
      jsonb_build_object('name', 'Theo Ilunga', 'email', 'theo@example.com'),
      jsonb_build_object('name', 'Nadia Brandt', 'email', 'nadia@example.com'))
  ));
  v_id := (v_made ->> 'exchangeId')::uuid;
  v_tok := v_made ->> 'organizerToken';

  select array_agg((value ->> 'id')::uuid order by ordinality),
         array_agg(value ->> 'token' order by ordinality)
    into v_p, v_t
  from jsonb_array_elements(v_made -> 'invitees') with ordinality;

  update invitees set status = 'Registered', registered_at = now()
  where exchange_id = v_id;

  insert into assignments (exchange_id, giver_id, receiver_id)
  values (v_id, v_p[1], v_p[2]), (v_id, v_p[2], v_p[3]),
         (v_id, v_p[3], v_p[4]), (v_id, v_p[4], v_p[1]);
  update exchanges set drawn_at = now() where id = v_id;

  -- ------------------------------------------------------------------
  -- Before anybody agrees, there is nothing to see
  -- ------------------------------------------------------------------

  -- Marisol gives to Rowan, so Rowan's giver is Marisol.
  v_view := my_giver(v_t[2]);

  perform assert('a receiver is told nothing before their giver agrees',
    not (v_view ->> 'revealed')::boolean
    and v_view ->> 'name' is null);
  perform assert('and no identifier for them is in the answer either',
    v_view::text not like '%Marisol%'
    and v_view::text not like '%' || v_p[1]::text || '%');
  perform assert('but they are told they may ask',
    (v_view ->> 'canAsk')::boolean
    and not (v_view ->> 'asked')::boolean);

  -- ------------------------------------------------------------------
  -- Asking goes to somebody the asker cannot name
  -- ------------------------------------------------------------------

  perform assert('asking is accepted',
    (request_reveal(v_t[2]) ->> 'asked')::boolean);

  perform assert('and lands on the giver, not the receiver',
    exists (select 1 from notifications
            where exchange_id = v_id and kind = 'reveal_prompt'
              and invitee_id = v_p[1])
    and not exists (select 1 from notifications
                    where exchange_id = v_id and kind = 'reveal_prompt'
                      and invitee_id = v_p[2]));

  perform assert('asking twice asks once',
    (select count(*) from notifications
     where exchange_id = v_id and kind = 'reveal_prompt') = 1);
  perform request_reveal(v_t[2]);
  perform assert('really once',
    (select count(*) from notifications
     where exchange_id = v_id and kind = 'reveal_prompt') = 1);

  perform assert('and still nothing is revealed by asking',
    not (my_giver(v_t[2]) ->> 'revealed')::boolean);

  -- ------------------------------------------------------------------
  -- The giver agrees, and only then
  -- ------------------------------------------------------------------

  perform allow_reveal(v_t[1]);

  v_view := my_giver(v_t[2]);
  perform assert('once the giver agrees, the receiver is told who',
    (v_view ->> 'revealed')::boolean
    and v_view ->> 'name' = 'Marisol Vega');
  perform assert('and there is nothing left to ask',
    not (v_view ->> 'canAsk')::boolean);

  perform assert('the receiver hears there is something to read',
    exists (select 1 from notifications
            where exchange_id = v_id and kind = 'giver_revealed'
              and invitee_id = v_p[2]));

  -- One person agreeing says nothing about anybody else.
  perform assert('nobody else in the exchange is revealed by it',
    not (my_giver(v_t[3]) ->> 'revealed')::boolean
    and not (my_giver(v_t[4]) ->> 'revealed')::boolean
    and not (my_giver(v_t[1]) ->> 'revealed')::boolean);

  -- ------------------------------------------------------------------
  -- The organizer learns nothing from any of it
  -- ------------------------------------------------------------------

  perform assert('the organizer still sees no pairing',
    not (organizer_view(v_tok)::text like '%assignment%')
    and not (organizer_view(v_tok)::text like '%reveal%'));

  -- ------------------------------------------------------------------
  -- A repair voids an agreement given for the old pairing
  --
  -- This is the one that matters. Marisol agreed to be named to
  -- Rowan. If Rowan leaves, Marisol inherits Theo - somebody she has
  -- never agreed to be named to.
  -- ------------------------------------------------------------------

  perform assert('the agreement is on the books',
    exists (select 1 from reveals
            where exchange_id = v_id and giver_id = v_p[1]
              and receiver_id = v_p[2]));

  perform remove_after_draw(v_tok, v_p[2]);

  perform assert('after the repair Marisol gives to Theo',
    (select receiver_id from assignments
     where exchange_id = v_id and giver_id = v_p[1]) = v_p[3]);

  perform assert('and Theo is not told who his giver is',
    not (my_giver(v_t[3]) ->> 'revealed')::boolean
    and my_giver(v_t[3]) ->> 'name' is null);

  perform assert('because consent was for the person who left',
    (select receiver_id from reveals
     where exchange_id = v_id and giver_id = v_p[1]) = v_p[2]);

  perform assert('and Theo may ask for himself',
    (my_giver(v_t[3]) ->> 'canAsk')::boolean);

  -- Agreeing again, for the new person, works and is separate.
  perform allow_reveal(v_t[1]);
  perform assert('agreeing again names them to the new person',
    (my_giver(v_t[3]) ->> 'revealed')::boolean
    and my_giver(v_t[3]) ->> 'name' = 'Marisol Vega');

  -- ------------------------------------------------------------------
  -- The queue asks on everybody's behalf, the morning after
  -- ------------------------------------------------------------------

  v_counts := queue_due_notifications();

  perform assert('givers who have not agreed are asked',
    (v_counts ->> 'revealPrompts')::int > 0);
  perform assert('and a giver who already agreed is not asked again',
    (select count(*) from notifications
     where exchange_id = v_id and kind = 'reveal_prompt'
       and invitee_id = v_p[1]) = 1);

  -- Somebody taken out has no assignment, so nothing to ask about.
  perform assert('and nobody asks on behalf of the person who left',
    not exists (select 1 from notifications
                where exchange_id = v_id and kind = 'reveal_prompt'
                  and invitee_id = v_p[2]));

  -- ------------------------------------------------------------------
  -- Not before the event
  -- ------------------------------------------------------------------

  v_made := create_exchange(jsonb_build_object(
    'name', 'Party is next week',
    'registrationDeadline', (current_date - 20)::text,
    'drawDate', (current_date - 10)::text,
    'eventDate', (current_date + 7)::text,
    'timeZone', 'America/New_York',
    'organizer', jsonb_build_object('name', 'Thea Brandt',
      'email', 'thea2@example.com', 'participating', false),
    'invitees', jsonb_build_array(
      jsonb_build_object('name', 'Rowan Hale', 'email', 'r2@example.com'),
      jsonb_build_object('name', 'Theo Ilunga', 'email', 't2@example.com'))));
  v_id := (v_made ->> 'exchangeId')::uuid;
  select array_agg((value ->> 'id')::uuid order by ordinality) into v_p
  from jsonb_array_elements(v_made -> 'invitees') with ordinality;
  update invitees set status = 'Registered' where exchange_id = v_id;
  insert into assignments (exchange_id, giver_id, receiver_id)
  values (v_id, v_p[1], v_p[2]), (v_id, v_p[2], v_p[1]);
  update exchanges set drawn_at = now() where id = v_id;

  perform queue_due_notifications();
  perform assert('nobody is asked before the event has happened',
    not exists (select 1 from notifications
                where exchange_id = v_id and kind = 'reveal_prompt'));

  -- But a receiver who wants to know can still ask for themselves.
  perform assert('while a receiver may still ask early',
    (request_reveal((select value ->> 'token'
                     from jsonb_array_elements(v_made -> 'invitees')
                     where value ->> 'email' = 't2@example.com')) ->> 'asked')::boolean);

  -- ------------------------------------------------------------------
  -- Somebody who volunteers before being asked is not then asked
  --
  -- The once-index stops a second prompt, but it cannot stop a first
  -- one, and a giver who has already pressed the button should not
  -- then be emailed asking whether they would like to. Needs its own
  -- exchange: in the one above everybody who agreed had been asked
  -- first, so the index was doing the work and this clause was never
  -- under test.
  -- ------------------------------------------------------------------

  v_made := create_exchange(jsonb_build_object(
    'name', 'Volunteered early',
    'registrationDeadline', (current_date - 20)::text,
    'drawDate', (current_date - 10)::text,
    'eventDate', (current_date - 2)::text,
    'timeZone', 'America/New_York',
    'organizer', jsonb_build_object('name', 'Thea Brandt',
      'email', 'thea3@example.com', 'participating', false),
    'invitees', jsonb_build_array(
      jsonb_build_object('name', 'Marisol Vega', 'email', 'm3@example.com'),
      jsonb_build_object('name', 'Rowan Hale', 'email', 'r3@example.com'))));
  v_id := (v_made ->> 'exchangeId')::uuid;
  select array_agg((value ->> 'id')::uuid order by ordinality),
         array_agg(value ->> 'token' order by ordinality)
    into v_p, v_t
  from jsonb_array_elements(v_made -> 'invitees') with ordinality;
  update invitees set status = 'Registered' where exchange_id = v_id;
  insert into assignments (exchange_id, giver_id, receiver_id)
  values (v_id, v_p[1], v_p[2]), (v_id, v_p[2], v_p[1]);
  update exchanges set drawn_at = now() where id = v_id;

  -- Marisol volunteers. Nobody asked her.
  perform allow_reveal(v_t[1]);
  perform assert('volunteering works without being asked first',
    (my_giver(v_t[2]) ->> 'revealed')::boolean
    and not exists (select 1 from notifications
                    where exchange_id = v_id and kind = 'reveal_prompt'));

  perform queue_due_notifications();

  perform assert('and the queue does not then ask her anyway',
    not exists (select 1 from notifications
                where exchange_id = v_id and kind = 'reveal_prompt'
                  and invitee_id = v_p[1]));
  perform assert('while the giver who said nothing is asked',
    exists (select 1 from notifications
            where exchange_id = v_id and kind = 'reveal_prompt'
              and invitee_id = v_p[2]));

  raise notice 'reveal: all assertions passed';
end;
$$;
