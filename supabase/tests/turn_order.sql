-- Who goes first, on the day.
--
-- The app names a starter and nothing else. What has to hold: a
-- starter is always somebody whose turn has not come, naming one
-- retires their whole cycle so no tap is wasted, and the number of
-- taps is exactly the number of cycles in the draw.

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
  v_r jsonb;
  v_prog jsonb;
  v_taps int;
begin
  -- Six people, deliberately two cycles: 1->2->3->1 and 4->5->6->4.
  v_made := create_exchange(jsonb_build_object(
    'name', 'Ceremony bench',
    'registrationDeadline', (current_date - 20)::text,
    'drawDate', (current_date - 10)::text,
    'timeZone', 'America/New_York',
    'organizer', jsonb_build_object(
      'name', 'Thea Brandt', 'email', 'thea@example.com',
      'participating', false),
    'invitees', jsonb_build_array(
      jsonb_build_object('name', 'Marisol Vega', 'email', 'm@example.com'),
      jsonb_build_object('name', 'Rowan Hale', 'email', 'r@example.com'),
      jsonb_build_object('name', 'Theo Ilunga', 'email', 't@example.com'),
      jsonb_build_object('name', 'Nadia Brandt', 'email', 'n@example.com'),
      jsonb_build_object('name', 'Caio Ferreira', 'email', 'c@example.com'),
      jsonb_build_object('name', 'Isa Moreau', 'email', 'i@example.com'))
  ));
  v_id := (v_made ->> 'exchangeId')::uuid;
  v_tok := v_made ->> 'organizerToken';
  select array_agg((value ->> 'id')::uuid order by ordinality) into v_p
  from jsonb_array_elements(v_made -> 'invitees') with ordinality;

  update invitees set status = 'Registered' where exchange_id = v_id;

  -- ------------------------------------------------------------------
  -- Before the draw there is no order to start
  -- ------------------------------------------------------------------

  begin
    perform next_turn_start(v_tok);
    perform assert('before the draw there is nothing to start', false);
  exception when check_violation then
    perform assert('before the draw there is nothing to start', true);
  end;

  insert into assignments (exchange_id, giver_id, receiver_id)
  values (v_id, v_p[1], v_p[2]), (v_id, v_p[2], v_p[3]), (v_id, v_p[3], v_p[1]),
         (v_id, v_p[4], v_p[5]), (v_id, v_p[5], v_p[6]), (v_id, v_p[6], v_p[4]);
  update exchanges set drawn_at = now() where id = v_id;

  perform assert('nothing has started yet',
    (turn_progress(v_tok) ->> 'remaining')::int = 6
    and jsonb_array_length(turn_progress(v_tok) -> 'started') = 0
    and not (turn_progress(v_tok) ->> 'done')::boolean);

  -- ------------------------------------------------------------------
  -- One tap retires a whole cycle
  -- ------------------------------------------------------------------

  v_r := next_turn_start(v_tok);

  perform assert('a starter is named',
    v_r ->> 'name' is not null);
  perform assert('and their whole cycle goes with them',
    (v_r ->> 'remaining')::int = 3);
  perform assert('which is three people, not one',
    (select count(*) from spent_turns(v_id)) = 3);
  perform assert('and it is a cycle, not three arbitrary people',
    (select count(*) from assignments a
     where a.exchange_id = v_id
       and a.giver_id in (select invitee_id from spent_turns(v_id))
       and a.receiver_id in (select invitee_id from spent_turns(v_id))) = 3);
  perform assert('with nothing finished yet',
    not (v_r ->> 'done')::boolean);

  -- ------------------------------------------------------------------
  -- The second tap cannot land on anybody who has gone
  -- ------------------------------------------------------------------

  declare
    v_first_cycle uuid[];
    v_second jsonb;
  begin
    select array_agg(invitee_id) into v_first_cycle from spent_turns(v_id);

    v_second := next_turn_start(v_tok);

    perform assert('the second starter is somebody new',
      not ((select id from invitees where name = v_second ->> 'name'
            and exchange_id = v_id) = any(v_first_cycle)));
    perform assert('and that empties the room',
      (v_second ->> 'remaining')::int = 0
      and (v_second ->> 'done')::boolean);
  end;

  perform assert('two cycles took exactly two taps',
    (select count(*) from turn_starts where exchange_id = v_id) = 2);

  -- Tapping again when everybody has gone says so rather than
  -- naming somebody a second time.
  v_r := next_turn_start(v_tok);
  perform assert('tapping past the end names nobody',
    (v_r ->> 'done')::boolean and v_r ->> 'name' is null);
  perform assert('and records nothing',
    (select count(*) from turn_starts where exchange_id = v_id) = 2);

  -- ------------------------------------------------------------------
  -- Coming back to it after the phone locked
  -- ------------------------------------------------------------------

  v_prog := turn_progress(v_tok);
  perform assert('the names already called are still there, in order',
    jsonb_array_length(v_prog -> 'started') = 2
    and (v_prog ->> 'done')::boolean
    and (v_prog ->> 'remaining')::int = 0);

  -- Its own statement before the assertion reads the table. A
  -- statement takes one snapshot, so calling reset_turns inside the
  -- assertion would leave the count beside it still looking at
  -- turn_starts as it was before the delete - and the test would
  -- fail against code that is working perfectly.
  v_prog := reset_turns(v_tok);

  perform assert('and starting over clears it',
    (v_prog ->> 'remaining')::int = 6
    and (select count(*) from turn_starts where exchange_id = v_id) = 0);

  -- ------------------------------------------------------------------
  -- Taps always equal cycles, whatever the shape
  --
  -- Three mutual pairs needs three taps; one long ring needs one.
  -- Getting this wrong is the difference between a working ceremony
  -- and an organizer tapping a dead button in front of everybody.
  -- ------------------------------------------------------------------

  delete from assignments where exchange_id = v_id;
  insert into assignments (exchange_id, giver_id, receiver_id)
  values (v_id, v_p[1], v_p[2]), (v_id, v_p[2], v_p[1]),
         (v_id, v_p[3], v_p[4]), (v_id, v_p[4], v_p[3]),
         (v_id, v_p[5], v_p[6]), (v_id, v_p[6], v_p[5]);

  v_taps := 0;
  loop
    v_r := next_turn_start(v_tok);
    exit when v_r ->> 'name' is null;
    v_taps := v_taps + 1;
    exit when v_taps > 10;
  end loop;

  perform assert('three mutual pairs take three taps',
    v_taps = 3);

  perform reset_turns(v_tok);

  delete from assignments where exchange_id = v_id;
  insert into assignments (exchange_id, giver_id, receiver_id)
  values (v_id, v_p[1], v_p[2]), (v_id, v_p[2], v_p[3]), (v_id, v_p[3], v_p[4]),
         (v_id, v_p[4], v_p[5]), (v_id, v_p[5], v_p[6]), (v_id, v_p[6], v_p[1]);

  v_taps := 0;
  loop
    v_r := next_turn_start(v_tok);
    exit when v_r ->> 'name' is null;
    v_taps := v_taps + 1;
    exit when v_taps > 10;
  end loop;

  perform assert('one ring round everybody takes one',
    v_taps = 1);

  -- ------------------------------------------------------------------
  -- Who is never named
  -- ------------------------------------------------------------------

  perform reset_turns(v_tok);

  -- Somebody a repair took out has no gift to give and no turn.
  delete from assignments where exchange_id = v_id;
  insert into assignments (exchange_id, giver_id, receiver_id)
  values (v_id, v_p[1], v_p[2]), (v_id, v_p[2], v_p[3]), (v_id, v_p[3], v_p[1]);
  update invitees set status = 'Invited'
  where id in (v_p[4], v_p[5], v_p[6]);

  v_r := next_turn_start(v_tok);
  perform assert('only people with a gift to give are named',
    (select id from invitees
     where exchange_id = v_id and name = v_r ->> 'name')
      in (v_p[1], v_p[2], v_p[3]));
  perform assert('and three of them is the whole room',
    (v_r ->> 'done')::boolean);

  -- An organizer sitting the draw out has no row in assignments and
  -- so is never called, which is the same mechanism.
  perform assert('an organizer who is not taking part is never named',
    not exists (
      select 1 from turn_starts s
      join invitees i on i.id = s.invitee_id
      where s.exchange_id = v_id and i.is_organizer));

  -- ------------------------------------------------------------------
  -- Who may ask
  -- ------------------------------------------------------------------

  begin
    perform next_turn_start('not-a-real-token');
    perform assert('a wrong organizer token starts nothing', false);
  exception when no_data_found then
    perform assert('a wrong organizer token starts nothing', true);
  end;

  begin
    perform turn_progress('not-a-real-token');
    perform assert('and reads nothing', false);
  exception when no_data_found then
    perform assert('and reads nothing', true);
  end;

  raise notice 'turn_order: all assertions passed';
end;
$$;
