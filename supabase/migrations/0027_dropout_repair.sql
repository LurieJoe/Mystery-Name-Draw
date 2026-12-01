-- 0027_dropout_repair.sql
--
-- Somebody leaves after the draw.
--
-- Until now the app had no answer: the organizer was given no tool and
-- no notification, because as far as the database was concerned nothing
-- had happened. Honest, but a December exchange of any size meets this.
--
-- If X leaves, X was buying for A and B was buying for X. Splice them -
-- B now buys for A - and the ring closes with nobody else touched. What
-- makes it worth doing is how little it gives away: A never knew who
-- their giver was, so a change of giver is invisible to them, and B
-- only learns their person left, which they would find out anyway.
--
-- The draw is a bipartite matching rather than one ring, so mutual
-- pairs happen: measured at 39.5% of 13-person draws. When X and B
-- were buying for each other, A is B, and the splice would have B
-- buying for themselves. A restriction can block it just as easily.
-- So there are three tiers, and the third one is honest about failing.
--
-- This runs on the organizer's say-so rather than the participant's.
-- On draw day a reassignment is free; three weeks in, somebody already
-- owns a present for the wrong person, and that is a decision for the
-- person running the exchange.

-- --------------------------------------------------------------------
-- Two kinds of notification, both of which can happen more than once
-- --------------------------------------------------------------------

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
    'dropout_repaired'
  ));

-- A second person can leave a week after the first, so neither of
-- these is once-per-exchange. The organizer's row carries no
-- invitee_id, which the index folds onto the exchange, so leaving
-- dropout_repaired in would cap it at one for the life of the
-- exchange and silently drop the rest.
drop index notifications_once_idx;

create unique index notifications_once_idx
  on notifications (exchange_id, kind, coalesce(invitee_id, exchange_id))
  where kind not in ('message_waiting', 'invitation', 'invitations_sent',
                     'match_changed', 'dropout_repaired');

-- --------------------------------------------------------------------
-- Is this pairing one somebody ruled out?
-- --------------------------------------------------------------------

/*
 * The same reading of the restrictions table the draw uses: 'give'
 * means the owner must not give to the other, 'receive' means the
 * owner must not receive from them. Both directions collapse to one
 * question - may this giver buy for this receiver - and the repair
 * has to ask it for every pairing it invents.
 */
create or replace function pairing_forbidden(
  p_exchange_id uuid,
  p_giver uuid,
  p_receiver uuid
)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from restrictions r
    where r.exchange_id = p_exchange_id
      and ((r.direction = 'give'
            and r.owner_invitee_id = p_giver
            and r.other_invitee_id = p_receiver)
        or (r.direction = 'receive'
            and r.owner_invitee_id = p_receiver
            and r.other_invitee_id = p_giver))
  );
$$;

-- --------------------------------------------------------------------
-- What would happen, in full, with the names still attached
-- --------------------------------------------------------------------

/*
 * Internal. Carries the ids of everybody it would move, which is
 * exactly what the organizer may not see, so nothing hands this
 * outward: repair_preview strips it to a shape and a count.
 */
create or replace function repair_plan(
  p_exchange_id uuid,
  p_leaver uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_a uuid;  -- who the leaver was buying for
  v_b uuid;  -- who was buying for the leaver
  v_c uuid;  -- the giver whose pairing we borrow, in a rotation
  v_d uuid;  -- and who they were buying for
  v_others int;
begin
  select receiver_id into v_a
  from assignments
  where exchange_id = p_exchange_id and giver_id = p_leaver;

  select giver_id into v_b
  from assignments
  where exchange_id = p_exchange_id and receiver_id = p_leaver;

  if v_a is null or v_b is null then
    return jsonb_build_object(
      'possible', false, 'reason', 'not-in-draw', 'giversAffected', 0);
  end if;

  -- Tier 1. B takes A, and nobody else moves.
  if v_a <> v_b and not pairing_forbidden(p_exchange_id, v_b, v_a) then
    return jsonb_build_object(
      'possible', true,
      'tier', 'splice',
      'giversAffected', 1,
      'leaver', p_leaver,
      'a', v_a,
      'b', v_b
    );
  end if;

  -- Tier 2. Borrow a pairing C -> D: B takes D, C takes A. Two
  -- people's matches change rather than one.
  --
  -- D may not be B, or B buys for themselves, and C may not be A for
  -- the same reason on the other side. Those two carry the weight.
  --
  -- The other two state requirements the schema already guarantees,
  -- and are kept because the next person to read this should not have
  -- to re-derive them. C cannot be B: assignments is keyed on
  -- (exchange_id, giver_id), so B has exactly one row, it is the one
  -- giving to the leaver, and the clause above excludes it. D cannot
  -- be A: A's only giver is the leaver, whose row is excluded too.
  -- Neither clause can be made to fail, so no test can cover them.
  select a.giver_id, a.receiver_id
    into v_c, v_d
  from assignments a
  where a.exchange_id = p_exchange_id
    and a.giver_id <> p_leaver
    and a.receiver_id <> p_leaver
    and a.giver_id <> v_b
    and a.receiver_id <> v_b
    and a.giver_id <> v_a
    and a.receiver_id <> v_a
    and not pairing_forbidden(p_exchange_id, v_b, a.receiver_id)
    and not pairing_forbidden(p_exchange_id, a.giver_id, v_a)
  order by a.giver_id
  limit 1;

  if v_c is not null then
    return jsonb_build_object(
      'possible', true,
      'tier', 'rotation',
      'giversAffected', 2,
      'leaver', p_leaver,
      'a', v_a,
      'b', v_b,
      'c', v_c,
      'd', v_d
    );
  end if;

  -- Tier 3. Say why, rather than inventing something.
  select count(*) into v_others
  from assignments
  where exchange_id = p_exchange_id
    and giver_id <> p_leaver
    and receiver_id <> p_leaver;

  return jsonb_build_object(
    'possible', false,
    'giversAffected', 0,
    'reason', case when v_others = 0 then 'too-small' else 'restricted' end
  );
end;
$$;

-- --------------------------------------------------------------------
-- What the organizer is shown before they decide
-- --------------------------------------------------------------------

/*
 * A shape and a count, never a pairing. The organizer has never been
 * able to see who drew whom and this is not the screen that changes
 * that, so the names of the people whose matches would move stay out
 * of the answer entirely.
 */
create or replace function repair_preview(
  p_organizer_token text,
  p_invitee_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_exchange_id uuid := exchange_for_organizer(p_organizer_token);
  v_name text;
  v_plan jsonb;
begin
  if v_exchange_id is null then
    raise exception 'No exchange for that link' using errcode = 'no_data_found';
  end if;

  select name into v_name
  from invitees
  where id = p_invitee_id and exchange_id = v_exchange_id;

  if v_name is null then
    raise exception 'That person is not in this exchange'
      using errcode = 'foreign_key_violation';
  end if;

  if (select drawn_at from exchanges where id = v_exchange_id) is null then
    raise exception 'The draw has not run, so take them off the list instead'
      using errcode = 'check_violation';
  end if;

  v_plan := repair_plan(v_exchange_id, p_invitee_id);

  return jsonb_build_object(
    'name', v_name,
    'possible', v_plan -> 'possible',
    'tier', v_plan -> 'tier',
    'giversAffected', v_plan -> 'giversAffected',
    'reason', v_plan -> 'reason'
  );
end;
$$;

-- --------------------------------------------------------------------
-- Do it
-- --------------------------------------------------------------------

/*
 * The plan is recomputed here rather than passed in. A preview the
 * organizer looked at five minutes ago may describe a draw that has
 * since changed, and a client that can name the pairings to write is
 * a client that can name them to read.
 */
create or replace function remove_after_draw(
  p_organizer_token text,
  p_invitee_id uuid
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_exchange_id uuid := exchange_for_organizer(p_organizer_token);
  v_exchange exchanges;
  v_leaver invitees;
  v_plan jsonb;
  v_tier text;
  v_a uuid;
  v_b uuid;
  v_c uuid;
  v_d uuid;
begin
  if v_exchange_id is null then
    raise exception 'No exchange for that link' using errcode = 'no_data_found';
  end if;

  select * into v_exchange from exchanges where id = v_exchange_id;

  select * into v_leaver
  from invitees
  where id = p_invitee_id and exchange_id = v_exchange_id;

  if v_leaver.id is null then
    raise exception 'That person is not in this exchange'
      using errcode = 'foreign_key_violation';
  end if;

  if v_exchange.drawn_at is null then
    raise exception 'The draw has not run, so take them off the list instead'
      using errcode = 'check_violation';
  end if;

  -- The organizer's own row belongs to the exchange rather than to a
  -- person, and the restrictions name it. Same reasoning as
  -- withdraw_registration, which refuses it too.
  if v_leaver.is_organizer then
    raise exception 'The organizer comes out of the draw from the exchange settings, not from here'
      using errcode = 'check_violation';
  end if;

  v_plan := repair_plan(v_exchange_id, p_invitee_id);

  if not (v_plan ->> 'possible')::boolean then
    raise exception 'No repair for taking % out: %', v_leaver.name, v_plan ->> 'reason'
      using errcode = 'check_violation';
  end if;

  v_tier := v_plan ->> 'tier';
  v_a := (v_plan ->> 'a')::uuid;
  v_b := (v_plan ->> 'b')::uuid;
  v_c := (v_plan ->> 'c')::uuid;
  v_d := (v_plan ->> 'd')::uuid;

  -- Every thread whose other end changes has to be emptied first.
  -- messages are keyed by (exchange_id, giver_id), which a rewire
  -- leaves alone, so B's conversation with the leaver would otherwise
  -- reappear inside the thread B now shares with somebody else - and
  -- the leaver's half of it would be labelled as that person's own
  -- words. The leaver's own thread goes on its own, cascaded from the
  -- assignment row below.
  delete from messages
  where exchange_id = v_exchange_id
    and giver_id in (v_b, v_c);

  -- Order matters: the leaver's row frees A's place as a receiver,
  -- and in a rotation C's move frees D's, so each update writes into
  -- a slot that is already empty. assignments is unique on
  -- (exchange_id, receiver_id) and would refuse any other order.
  delete from assignments
  where exchange_id = v_exchange_id and giver_id = p_invitee_id;

  if v_tier = 'rotation' then
    update assignments set receiver_id = v_a
    where exchange_id = v_exchange_id and giver_id = v_c;

    update assignments set receiver_id = v_d
    where exchange_id = v_exchange_id and giver_id = v_b;
  else
    update assignments set receiver_id = v_a
    where exchange_id = v_exchange_id and giver_id = v_b;
  end if;

  -- The leaver, emptied out the same way withdrawing before the draw
  -- empties somebody: their own choices go, a restriction the
  -- organizer set about them survives, and every link that was
  -- emailed to them stops working.
  delete from restrictions
  where owner_invitee_id = p_invitee_id and not set_by_organizer;

  delete from invitee_tokens where invitee_id = p_invitee_id;

  update invitees
  set status = 'Invited',
      wishlist = null,
      preferences = null,
      registered_at = null,
      invitee_token_hash = token_hash(new_token())
  where id = p_invitee_id;

  -- B's person left. Theirs is the email that has to land.
  --
  -- The context says why and nothing else. No name goes in it: the
  -- email cannot print one anyway - the same rule that keeps the
  -- drawn name out of the draw email - and a name sitting unused in
  -- this table is a pairing written down for no reason.
  insert into notifications (exchange_id, invitee_id, to_email, kind, context)
  select v_exchange_id, v_b, i.email, 'match_changed',
         jsonb_build_object('because', 'left')
  from invitees i
  where i.id = v_b;

  -- C was not involved and is being moved anyway, so their email says
  -- that rather than claiming somebody they were buying for left.
  if v_tier = 'rotation' then
    insert into notifications (exchange_id, invitee_id, to_email, kind, context)
    select v_exchange_id, v_c, i.email, 'match_changed',
           jsonb_build_object('because', 'reshuffled')
    from invitees i
    where i.id = v_c;
  end if;

  -- And the organizer hears it is done, in the same terms they were
  -- asked to confirm it: a name and a count.
  insert into notifications (exchange_id, invitee_id, to_email, kind, context)
  values (v_exchange_id, null, v_exchange.organizer_email, 'dropout_repaired',
          jsonb_build_object(
            'leftName', v_leaver.name,
            'giversAffected', v_plan -> 'giversAffected',
            'tier', v_tier));

  return jsonb_build_object(
    'removed', v_leaver.name,
    'tier', v_tier,
    'giversAffected', v_plan -> 'giversAffected'
  );
end;
$$;

revoke all on function pairing_forbidden(uuid, uuid, uuid) from public;
revoke all on function repair_plan(uuid, uuid) from public;
revoke all on function repair_preview(text, uuid) from public;
revoke all on function remove_after_draw(text, uuid) from public;

-- repair_plan and pairing_forbidden stay unreachable from outside:
-- they answer with pairings, and the only callers that may see those
-- are the two above.
grant execute on function repair_preview(text, uuid) to anon;
grant execute on function remove_after_draw(text, uuid) to anon;
