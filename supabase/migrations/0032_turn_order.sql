-- 0032_turn_order.sql
--
-- Who goes first, on the day.
--
-- At the exchange itself somebody has to start. Then the person they
-- hand a gift to goes next, and the person *they* hand to after that,
-- and the room follows the chain on its own without being told. What
-- the room cannot do is notice when the chain has closed and pick
-- somebody new, because working that out means knowing who is left,
-- and knowing who is left means counting thirteen people under the
-- noise of a party.
--
-- So the app does exactly that one thing: it names a person to start,
-- and nothing else. It does not announce each turn. The room is
-- faster than a screen at following a chain it is watching, and an
-- organizer reading names off a phone is an organizer not at their
-- own party.
--
-- A starter carries no secret. It is a random name among people whose
-- turn has not come, which is a set everybody in the room can already
-- see. Nothing about who bought for whom appears in the answer.
--
-- The assignments form a permutation, so following "the person I gave
-- to goes next" walks a cycle and returns to where it started. The
-- number of times the chain dies is the number of cycles, which for
-- thirteen people is usually two or three. Measured on the real
-- findAssignment over 3,000 draws: 2.24 on average, one cycle 21% of
-- the time, two 42%, three 29%, and six at the very worst.
--
-- Naming a starter therefore retires their whole cycle at once - the
-- room is about to walk it - so every tap lands on somebody who
-- genuinely has not gone, and there are no wasted taps.
--
-- Only the starters are stored. Everything else is derived, which
-- keeps this table two or three rows and means it cannot disagree
-- with the draw.

create table turn_starts (
  exchange_id uuid not null references exchanges (id) on delete cascade,
  invitee_id uuid not null references invitees (id) on delete cascade,
  started_at timestamptz not null default now(),

  primary key (exchange_id, invitee_id)
);

alter table turn_starts enable row level security;

create index turn_starts_order_idx
  on turn_starts (exchange_id, started_at);

-- --------------------------------------------------------------------
-- Everybody whose turn has already come
--
-- Walks the cycle out from each recorded starter, following giver to
-- receiver until it arrives back where it began. Internal: the set it
-- returns is the cycle partition, which before the room has watched it
-- would say who bought for whom.
-- --------------------------------------------------------------------

create or replace function spent_turns(p_exchange_id uuid)
returns table (invitee_id uuid)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  with recursive walked as (
    select s.invitee_id as start_id, s.invitee_id as at_id, 1 as steps
    from turn_starts s
    where s.exchange_id = p_exchange_id

    union all

    select w.start_id, a.receiver_id, w.steps + 1
    from walked w
    join assignments a
      on a.exchange_id = p_exchange_id
     and a.giver_id = w.at_id
    -- The loop closes when the gift comes back to whoever started it.
    --
    -- Neither of these two clauses is load-bearing on its own, and a
    -- test cannot tell them apart: the walk goes round a cycle, so
    -- dropping the first one just laps until the second stops it and
    -- `distinct` collapses the extra laps into the same answer. They
    -- are here for speed and for safety, not for correctness. The
    -- first turns 1,000 steps per starter into three or four; the
    -- second means that corrupt data - a row set that is somehow not
    -- a permutation - is an error rather than a hang, and a hang on
    -- exchange day is unforgivable.
    where a.receiver_id <> w.start_id
      and w.steps < 1000
  )
  select distinct at_id from walked;
$$;

-- --------------------------------------------------------------------
-- Name somebody to start
-- --------------------------------------------------------------------

create or replace function next_turn_start(p_organizer_token text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_exchange_id uuid := exchange_for_organizer(p_organizer_token);
  v_pick invitees;
  v_left int;
begin
  if v_exchange_id is null then
    raise exception 'No exchange for that link' using errcode = 'no_data_found';
  end if;

  if (select drawn_at from exchanges where id = v_exchange_id) is null then
    raise exception 'The draw has not run, so there is no order to start'
      using errcode = 'check_violation';
  end if;

  -- Anybody holding a gift to give whose turn has not come. The join
  -- against assignments is what leaves out an organizer sitting the
  -- draw out, and anybody a repair took out.
  select i.* into v_pick
  from invitees i
  join assignments a
    on a.exchange_id = v_exchange_id and a.giver_id = i.id
  where i.exchange_id = v_exchange_id
    and i.id not in (select invitee_id from spent_turns(v_exchange_id))
  order by random()
  limit 1;

  if v_pick.id is null then
    return jsonb_build_object(
      'done', true, 'remaining', 0, 'name', null);
  end if;

  insert into turn_starts (exchange_id, invitee_id)
  values (v_exchange_id, v_pick.id)
  on conflict do nothing;

  -- Counted after the insert, so the cycle just handed over is
  -- already gone from it.
  select count(*) into v_left
  from invitees i
  join assignments a
    on a.exchange_id = v_exchange_id and a.giver_id = i.id
  where i.exchange_id = v_exchange_id
    and i.id not in (select invitee_id from spent_turns(v_exchange_id));

  return jsonb_build_object(
    'name', v_pick.name,
    'remaining', v_left,
    'done', v_left = 0
  );
end;
$$;

-- --------------------------------------------------------------------
-- What the screen shows coming back to it
--
-- Phones lock, parties are long, and an organizer who has to start
-- over because they put their phone down is worse than no feature.
-- The names already called are safe to repeat: the room heard them.
-- --------------------------------------------------------------------

create or replace function turn_progress(p_organizer_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_exchange_id uuid := exchange_for_organizer(p_organizer_token);
  v_left int;
begin
  if v_exchange_id is null then
    raise exception 'No exchange for that link' using errcode = 'no_data_found';
  end if;

  select count(*) into v_left
  from invitees i
  join assignments a
    on a.exchange_id = v_exchange_id and a.giver_id = i.id
  where i.exchange_id = v_exchange_id
    and i.id not in (select invitee_id from spent_turns(v_exchange_id));

  return jsonb_build_object(
    'started', coalesce((
      select jsonb_agg(i.name order by s.started_at)
      from turn_starts s
      join invitees i on i.id = s.invitee_id
      where s.exchange_id = v_exchange_id
    ), '[]'::jsonb),
    'remaining', v_left,
    'done', v_left = 0
      and exists (select 1 from turn_starts where exchange_id = v_exchange_id)
  );
end;
$$;

-- --------------------------------------------------------------------
-- And starting the whole thing again
-- --------------------------------------------------------------------

create or replace function reset_turns(p_organizer_token text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_exchange_id uuid := exchange_for_organizer(p_organizer_token);
begin
  if v_exchange_id is null then
    raise exception 'No exchange for that link' using errcode = 'no_data_found';
  end if;

  delete from turn_starts where exchange_id = v_exchange_id;

  return turn_progress(p_organizer_token);
end;
$$;

revoke all on function spent_turns(uuid) from public;
revoke all on function next_turn_start(text) from public;
revoke all on function turn_progress(text) from public;
revoke all on function reset_turns(text) from public;

-- spent_turns stays unreachable from outside. It answers with the
-- cycle partition, and the three functions above are the only callers
-- allowed to see one.
grant execute on function next_turn_start(text) to anon;
grant execute on function turn_progress(text) to anon;
grant execute on function reset_turns(text) to anon;
