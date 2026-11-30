-- Tell the organizer the draw happened.
--
-- They heard when it failed and never when it worked. An organizer
-- taking part got the participant email, which says they have
-- somebody to buy for and nothing about the exchange; an organizer
-- sitting it out got nothing at all, and had no way of knowing the
-- thing they set up had run.
--
-- A count, and never a pairing.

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
    'registration_roll_call'
  ));

-- Lifted from its current definition with the queueing added.

create or replace function record_draw(
  p_exchange_id uuid,
  p_pairs jsonb
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_exchange exchanges;
  v_expected int;
  v_givers int;
  v_receivers int;
  v_self int;
begin
  select * into v_exchange from exchanges where id = p_exchange_id;

  if v_exchange.id is null then
    raise exception 'No such exchange' using errcode = 'no_data_found';
  end if;

  if v_exchange.drawn_at is not null then
    raise exception 'This exchange has already been drawn'
      using errcode = 'unique_violation';
  end if;

  select count(*) into v_expected from invitees
  where exchange_id = p_exchange_id and status = 'Registered';

  if v_expected < 2 then
    raise exception 'A draw needs at least two people, and this one has %', v_expected
      using errcode = 'check_violation';
  end if;

  select count(distinct value ->> 'giverId'),
         count(distinct value ->> 'receiverId'),
         count(*) filter (where value ->> 'giverId' = value ->> 'receiverId')
  into v_givers, v_receivers, v_self
  from jsonb_array_elements(p_pairs);

  if v_givers <> v_expected or v_receivers <> v_expected then
    raise exception 'The draw covers % givers and % receivers, but the exchange has % people', v_givers, v_receivers, v_expected
      using errcode = 'check_violation';
  end if;

  if v_self > 0 then
    raise exception 'Somebody was matched with themselves'
      using errcode = 'check_violation';
  end if;

  -- Both ends, not just the giver. The assignments table references
  -- invitees without scoping to an exchange, so a receiver belonging
  -- to a different exchange satisfies the foreign key and the counts
  -- above, and my_assignment would then hand that person's name and
  -- wishlist to somebody they have never met.
  if exists (
    select 1
    from jsonb_array_elements(p_pairs) pair
    cross join lateral (
      values ((pair.value ->> 'giverId')::uuid),
             ((pair.value ->> 'receiverId')::uuid)
    ) as side(person_id)
    left join invitees i
      on i.id = side.person_id
     and i.exchange_id = p_exchange_id
     and i.status = 'Registered'
    where i.id is null
  ) then
    raise exception 'The draw names somebody who is not registered in this exchange'
      using errcode = 'foreign_key_violation';
  end if;

  -- Every forbidden pairing honored. The algorithm already guarantees
  -- this; the check is here because nobody can read the result back to
  -- find out, so a bug would be invisible and permanent.
  if exists (
    select 1
    from jsonb_array_elements(p_pairs) pair
    join jsonb_array_elements(
      drawable_exchange(p_exchange_id) -> 'forbidden'
    ) f
      on f.value ->> 'giverId' = pair.value ->> 'giverId'
     and f.value ->> 'receiverId' = pair.value ->> 'receiverId'
  ) then
    raise exception 'The draw uses a pairing a restriction forbids'
      using errcode = 'check_violation';
  end if;

  insert into assignments (exchange_id, giver_id, receiver_id)
  select p_exchange_id,
         (value ->> 'giverId')::uuid,
         (value ->> 'receiverId')::uuid
  from jsonb_array_elements(p_pairs);

  update exchanges
  set drawn_at = now(),
      draw_claimed_at = null,
      draw_error = null
  where id = p_exchange_id;

  /*
   * The emails, queued in this same transaction.
   *
   * A draw that happened with nobody told is worse than one that did
   * not happen: the exchange looks finished, everybody is waiting,
   * and there is no signal that anything went wrong. Writing the
   * assignments and the outbox together means the only way to have a
   * draw is to have the emails queued for it.
   *
   * Unsubscribed people are included here and nowhere else. Opting
   * out means no reminders; it should not mean never finding out who
   * you are buying for, which is the thing they registered for.
   */
  insert into notifications (exchange_id, invitee_id, to_email, kind)
  select p_exchange_id, i.id, i.email, 'draw_result'
  from invitees i
  where i.exchange_id = p_exchange_id
    and i.status = 'Registered'
  on conflict do nothing;

  /*
   * And the organizer, who until now heard only when it failed.
   *
   * A count, never a pairing. This is the one email where a summary
   * of who drew whom would feel natural to write, and it is the one
   * thing the whole app exists to withhold - from them above all,
   * since they are the only person with a reason to want it.
   */
  insert into notifications (exchange_id, invitee_id, to_email, kind, context)
  select p_exchange_id, null, e.organizer_email, 'draw_complete',
         jsonb_build_object('people', v_expected)
  from exchanges e
  where e.id = p_exchange_id
  on conflict do nothing;

  return jsonb_build_object('drawn', v_expected);
end;
$$;

revoke all on function record_draw(uuid, jsonb) from public, anon;
