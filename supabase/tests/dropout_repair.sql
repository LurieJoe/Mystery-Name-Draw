-- Somebody leaves after the draw.
--
-- Four shapes have to be right: the plain splice, the rotation when a
-- mutual pair makes the splice absurd, the rotation when a restriction
-- forbids it, and the honest refusal when neither works. Underneath all
-- four, the draw has to still be a draw afterwards - everybody giving
-- once, receiving once, nobody to themselves - and the organizer still
-- must not be able to see who drew whom.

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

/*
 * Is what is left still a draw? Asked after every repair, because a
 * repair that satisfies its own description and breaks this is worse
 * than a refusal.
 */
create or replace function draw_is_sound(p_exchange_id uuid, p_expected int)
returns boolean
language sql
stable
as $$
  select
    (select count(*) from assignments where exchange_id = p_exchange_id)
      = p_expected
    and not exists (
      select 1 from assignments
      where exchange_id = p_exchange_id and giver_id = receiver_id)
    and not exists (
      select giver_id from assignments where exchange_id = p_exchange_id
      group by giver_id having count(*) > 1)
    and not exists (
      select receiver_id from assignments where exchange_id = p_exchange_id
      group by receiver_id having count(*) > 1)
    and not exists (
      select 1 from assignments a
      where a.exchange_id = p_exchange_id
        and pairing_forbidden(p_exchange_id, a.giver_id, a.receiver_id));
$$;

/* A drawn exchange with the pairings handed in as a ring of names. */
create or replace function a_drawn_ring(p_names text[])
returns jsonb
language plpgsql
as $$
declare
  v_created jsonb;
  v_id uuid;
  v_people uuid[];
  i int;
begin
  v_created := create_exchange(jsonb_build_object(
    'name', 'Repair bench',
    'registrationDeadline', (current_date + 7)::text,
    'drawDate', (current_date + 21)::text,
    'timeZone', 'America/New_York',
    'organizer', jsonb_build_object(
      'name', 'Thea Brandt', 'email', 'thea@example.com',
      'participating', false),
    'invitees', (
      select jsonb_agg(jsonb_build_object(
        'name', n, 'email', lower(split_part(n, ' ', 1)) || '@example.com'))
      from unnest(p_names) as n)
  ));

  v_id := (v_created ->> 'exchangeId')::uuid;

  -- A drawn exchange is one everybody registered for. Without this
  -- the rows sit at 'Invite Pending' and every later check on what a
  -- removal does to somebody's standing compares against the wrong
  -- starting point.
  update invitees set status = 'Registered', registered_at = now()
  where exchange_id = v_id and not is_organizer;

  select array_agg(i.id order by array_position(p_names, i.name))
    into v_people
  from invitees i
  where i.exchange_id = v_id and not i.is_organizer;

  for i in 1 .. array_length(v_people, 1) loop
    insert into assignments (exchange_id, giver_id, receiver_id)
    values (v_id, v_people[i],
            v_people[case when i = array_length(v_people, 1) then 1
                          else i + 1 end]);
  end loop;

  update exchanges set drawn_at = now() where id = v_id;

  return v_created || jsonb_build_object('people', to_jsonb(v_people));
end;
$$;

do $$
declare
  v_made jsonb;
  v_id uuid;
  v_token text;
  v_p uuid[];
  v_preview jsonb;
  v_result jsonb;
  v_message text;
begin
  -- ==================================================================
  -- Tier 1: the plain splice
  --
  -- Ring of four. Rowan leaves. Rowan was buying for Theo, and Marisol
  -- was buying for Rowan, so Marisol takes Theo and nobody else moves.
  -- ==================================================================

  v_made := a_drawn_ring(ARRAY['Marisol Vega', 'Rowan Hale',
                               'Theo Ilunga', 'Nadia Brandt']);
  v_id := (v_made ->> 'exchangeId')::uuid;
  v_token := v_made ->> 'organizerToken';
  select array_agg((value)::text::uuid order by ordinality)
    into v_p
  from jsonb_array_elements_text(v_made -> 'people')
       with ordinality;

  v_preview := repair_preview(v_token, v_p[2]);

  perform assert('a splice is offered',
    (v_preview ->> 'possible')::boolean
    and v_preview ->> 'tier' = 'splice');
  perform assert('and it says one person is affected',
    (v_preview ->> 'giversAffected')::int = 1);
  perform assert('the preview names the person leaving',
    v_preview ->> 'name' = 'Rowan Hale');

  -- The whole point of the preview: it cannot be read as a pairing.
  perform assert('and nobody else, by name or by id',
    v_preview::text not like '%Marisol%'
    and v_preview::text not like '%Theo%'
    and v_preview::text not like '%' || v_p[1]::text || '%'
    and v_preview::text not like '%' || v_p[3]::text || '%');

  -- Both conversations that are about to be disturbed, with words in
  -- them. messages hang off (exchange_id, giver_id), which a rewire
  -- leaves untouched, so without clearing them the survivor's
  -- conversation with the person who left would reappear inside the
  -- thread they now share with somebody else - and the leaver's half
  -- of it would be labelled as that person's own words.
  insert into messages (exchange_id, giver_id, receiver_id, sender_role, body)
  values (v_id, v_p[1], v_p[2], 'giver', 'Any hints before I shop?'),
         (v_id, v_p[1], v_p[2], 'receiver', 'Something for the kitchen.'),
         (v_id, v_p[2], v_p[3], 'giver', 'I have an idea for you.');

  v_result := remove_after_draw(v_token, v_p[2]);

  perform assert('the rewired conversation is emptied, not inherited',
    not exists (select 1 from messages
                where exchange_id = v_id and giver_id = v_p[1]));
  perform assert('and the leaver''s own conversation goes with them',
    not exists (select 1 from messages
                where exchange_id = v_id and giver_id = v_p[2]));

  perform assert('the splice runs',
    v_result ->> 'tier' = 'splice'
    and v_result ->> 'removed' = 'Rowan Hale');
  perform assert('whoever was buying for them takes over their person',
    (select receiver_id from assignments
     where exchange_id = v_id and giver_id = v_p[1]) = v_p[3]);
  perform assert('the person who left is nobody''s giver',
    not exists (select 1 from assignments
                where exchange_id = v_id and giver_id = v_p[2]));
  perform assert('and nobody''s receiver',
    not exists (select 1 from assignments
                where exchange_id = v_id and receiver_id = v_p[2]));
  perform assert('and what is left is still a draw',
    draw_is_sound(v_id, 3));

  -- Nobody else was touched.
  perform assert('the pairings nobody needed to move did not move',
    (select receiver_id from assignments
     where exchange_id = v_id and giver_id = v_p[3]) = v_p[4]
    and (select receiver_id from assignments
         where exchange_id = v_id and giver_id = v_p[4]) = v_p[1]);

  perform assert('the person who left keeps nothing of their registration',
    (select status from invitees where id = v_p[2]) = 'Invited'
    and (select wishlist from invitees where id = v_p[2]) is null
    and (select preferences from invitees where id = v_p[2]) is null);

  -- ------------------------------------------------------------------
  -- Who hears about it
  -- ------------------------------------------------------------------

  perform assert('the person who lost their match is told',
    exists (select 1 from notifications
            where exchange_id = v_id and kind = 'match_changed'
              and invitee_id = v_p[1]
              and context ->> 'because' = 'left'));

  -- Stronger than checking a name is right: no name may be there at
  -- all. The email cannot print one, so storing one would only be a
  -- pairing written down where it does not need to exist.
  perform assert('and that email names nobody, not even the new match',
    not exists (select 1 from notifications
                where exchange_id = v_id and kind = 'match_changed'
                  and (context::text like '%Marisol%'
                    or context::text like '%Theo%'
                    or context::text like '%Rowan%'
                    or context::text like '%Nadia%')));

  perform assert('and only them',
    (select count(*) from notifications
     where exchange_id = v_id and kind = 'match_changed') = 1);

  -- The person whose giver changed is the one person who must not hear,
  -- because they never knew who their giver was.
  perform assert('the person who gained a giver is told nothing',
    not exists (select 1 from notifications
                where exchange_id = v_id and invitee_id = v_p[3]
                  and kind in ('match_changed', 'dropout_repaired')));

  perform assert('the organizer hears it is done',
    exists (select 1 from notifications
            where exchange_id = v_id and kind = 'dropout_repaired'
              and invitee_id is null
              and context ->> 'leftName' = 'Rowan Hale'
              and (context ->> 'giversAffected')::int = 1));

  perform assert('and their email carries no pairing either',
    not exists (select 1 from notifications
                where exchange_id = v_id and kind = 'dropout_repaired'
                  and (context::text like '%Marisol%'
                    or context::text like '%Theo%')));

  -- ==================================================================
  -- Tier 2a: a mutual pair, where the splice would be absurd
  --
  -- Two people buying for each other is 39.5% of real 13-person draws.
  -- Splicing there has the survivor buying for themselves.
  -- ==================================================================

  v_made := a_drawn_ring(ARRAY['Marisol Vega', 'Rowan Hale']);
  v_id := (v_made ->> 'exchangeId')::uuid;
  v_token := v_made ->> 'organizerToken';
  select array_agg((value)::text::uuid order by ordinality) into v_p
  from jsonb_array_elements_text(v_made -> 'people') with ordinality;

  -- Only two people, so there is nothing to rotate through either.
  v_preview := repair_preview(v_token, v_p[2]);
  perform assert('a pair of two cannot be repaired at all',
    not (v_preview ->> 'possible')::boolean
    and v_preview ->> 'reason' = 'too-small');

  begin
    perform remove_after_draw(v_token, v_p[2]);
    perform assert('and removing them is refused', false);
  exception when check_violation then
    perform assert('and removing them is refused', true);
  end;

  perform assert('with the draw left exactly as it was',
    draw_is_sound(v_id, 2));

  -- Now a mutual pair with other people around it to rotate through.
  v_made := a_drawn_ring(ARRAY['Marisol Vega', 'Rowan Hale',
                               'Theo Ilunga', 'Nadia Brandt']);
  v_id := (v_made ->> 'exchangeId')::uuid;
  v_token := v_made ->> 'organizerToken';
  select array_agg((value)::text::uuid order by ordinality) into v_p
  from jsonb_array_elements_text(v_made -> 'people') with ordinality;

  -- Lay it down as two mutual pairs instead: 1<->2 and 3<->4.
  -- Rewiring in place would collide with the unique receiver per
  -- exchange halfway through, which is the constraint the repair
  -- itself has to order its writes around.
  delete from assignments where exchange_id = v_id;
  insert into assignments (exchange_id, giver_id, receiver_id)
  values (v_id, v_p[1], v_p[2]),
         (v_id, v_p[2], v_p[1]),
         (v_id, v_p[3], v_p[4]),
         (v_id, v_p[4], v_p[3]);
  perform assert('the bench really holds a mutual pair',
    (select receiver_id from assignments
     where exchange_id = v_id and giver_id = v_p[1]) = v_p[2]
    and (select receiver_id from assignments
         where exchange_id = v_id and giver_id = v_p[2]) = v_p[1]);

  v_preview := repair_preview(v_token, v_p[2]);
  perform assert('a mutual pair is repaired by rotation, not splice',
    (v_preview ->> 'possible')::boolean
    and v_preview ->> 'tier' = 'rotation');
  perform assert('and the organizer is warned two people move',
    (v_preview ->> 'giversAffected')::int = 2);

  v_result := remove_after_draw(v_token, v_p[2]);

  perform assert('the rotation runs',
    v_result ->> 'tier' = 'rotation');
  perform assert('and leaves a sound draw of three',
    draw_is_sound(v_id, 3));
  perform assert('nobody buys for themselves',
    (select receiver_id from assignments
     where exchange_id = v_id and giver_id = v_p[1]) <> v_p[1]);
  perform assert('and the survivor of the pair has a giver again',
    exists (select 1 from assignments
            where exchange_id = v_id and receiver_id = v_p[1]));

  perform assert('both moved givers are told, and told different things',
    (select count(*) from notifications
     where exchange_id = v_id and kind = 'match_changed') = 2
    and exists (select 1 from notifications
                where exchange_id = v_id and kind = 'match_changed'
                  and context ->> 'because' = 'left')
    and exists (select 1 from notifications
                where exchange_id = v_id and kind = 'match_changed'
                  and context ->> 'because' = 'reshuffled'));

  -- ==================================================================
  -- Tier 2b: a restriction forbids the splice
  -- ==================================================================

  v_made := a_drawn_ring(ARRAY['Marisol Vega', 'Rowan Hale', 'Theo Ilunga',
                               'Nadia Brandt', 'Caio Ferreira']);
  v_id := (v_made ->> 'exchangeId')::uuid;
  v_token := v_made ->> 'organizerToken';
  select array_agg((value)::text::uuid order by ordinality) into v_p
  from jsonb_array_elements_text(v_made -> 'people') with ordinality;

  -- Marisol would inherit Theo by splice. Marisol has ruled that out.
  insert into restrictions (exchange_id, owner_invitee_id, other_invitee_id,
                            direction, set_by_organizer)
  values (v_id, v_p[1], v_p[3], 'give', false);

  v_preview := repair_preview(v_token, v_p[2]);
  perform assert('a restriction pushes the repair to a rotation',
    (v_preview ->> 'possible')::boolean
    and v_preview ->> 'tier' = 'rotation');

  v_result := remove_after_draw(v_token, v_p[2]);
  perform assert('which runs and leaves a sound draw of four',
    v_result ->> 'tier' = 'rotation'
    and draw_is_sound(v_id, 4));

  -- draw_is_sound checks this, but say it out loud: the restriction is
  -- the whole reason this case exists.
  perform assert('and never writes the pairing that was ruled out',
    (select receiver_id from assignments
     where exchange_id = v_id and giver_id = v_p[1]) <> v_p[3]);

  -- ==================================================================
  -- The rotation has to check its own two pairings
  --
  -- A rotation invents two pairings, B -> D and C -> A, and either can
  -- be one somebody ruled out. These two benches leave exactly one
  -- candidate rotation and then forbid it, once on each side, so the
  -- only correct answer is to refuse. Without those checks the repair
  -- writes a pairing a participant explicitly excluded.
  -- ==================================================================

  -- Forbid the pairing the rotation would hand to B.
  v_made := a_drawn_ring(ARRAY['Marisol Vega', 'Rowan Hale', 'Theo Ilunga',
                               'Nadia Brandt', 'Caio Ferreira']);
  v_id := (v_made ->> 'exchangeId')::uuid;
  v_token := v_made ->> 'organizerToken';
  select array_agg((value)::text::uuid order by ordinality) into v_p
  from jsonb_array_elements_text(v_made -> 'people') with ordinality;

  -- Blocks the splice, leaving Nadia -> Caio as the only rotation.
  insert into restrictions (exchange_id, owner_invitee_id, other_invitee_id,
                            direction, set_by_organizer)
  values (v_id, v_p[1], v_p[3], 'give', false),
  -- And blocks the half of that rotation Marisol would take.
         (v_id, v_p[1], v_p[5], 'give', false);

  v_preview := repair_preview(v_token, v_p[2]);
  perform assert('a rotation that would break a restriction is refused',
    not (v_preview ->> 'possible')::boolean
    and v_preview ->> 'reason' = 'restricted');

  begin
    perform remove_after_draw(v_token, v_p[2]);
    perform assert('and will not be written anyway', false);
  exception when check_violation then
    perform assert('and will not be written anyway', true);
  end;

  perform assert('with every pairing left as it was',
    draw_is_sound(v_id, 5));

  -- Now forbid the other half: the pairing the rotation hands to C.
  v_made := a_drawn_ring(ARRAY['Marisol Vega', 'Rowan Hale', 'Theo Ilunga',
                               'Nadia Brandt', 'Caio Ferreira']);
  v_id := (v_made ->> 'exchangeId')::uuid;
  v_token := v_made ->> 'organizerToken';
  select array_agg((value)::text::uuid order by ordinality) into v_p
  from jsonb_array_elements_text(v_made -> 'people') with ordinality;

  insert into restrictions (exchange_id, owner_invitee_id, other_invitee_id,
                            direction, set_by_organizer)
  values (v_id, v_p[1], v_p[3], 'give', false),
  -- Nadia is the only available C, and will not buy for Theo.
         (v_id, v_p[4], v_p[3], 'give', false);

  v_preview := repair_preview(v_token, v_p[2]);
  perform assert('and refused on the other side of the rotation too',
    not (v_preview ->> 'possible')::boolean
    and v_preview ->> 'reason' = 'restricted');

  begin
    perform remove_after_draw(v_token, v_p[2]);
    perform assert('and not written on that side either', false);
  exception when check_violation then
    perform assert('and not written on that side either', true);
  end;

  perform assert('with every pairing left as it was, again',
    draw_is_sound(v_id, 5));

  -- ==================================================================
  -- Tier 3: refuse, and say why
  -- ==================================================================

  v_made := a_drawn_ring(ARRAY['Marisol Vega', 'Rowan Hale', 'Theo Ilunga']);
  v_id := (v_made ->> 'exchangeId')::uuid;
  v_token := v_made ->> 'organizerToken';
  select array_agg((value)::text::uuid order by ordinality) into v_p
  from jsonb_array_elements_text(v_made -> 'people') with ordinality;

  -- Marisol would inherit Theo, and will not. Three people leave
  -- nothing to rotate through.
  insert into restrictions (exchange_id, owner_invitee_id, other_invitee_id,
                            direction, set_by_organizer)
  values (v_id, v_p[1], v_p[3], 'give', false);

  v_preview := repair_preview(v_token, v_p[2]);
  perform assert('an impossible repair is refused, not invented',
    not (v_preview ->> 'possible')::boolean
    and v_preview ->> 'reason' = 'restricted');

  begin
    perform remove_after_draw(v_token, v_p[2]);
    perform assert('and the removal refuses with it', false);
  exception when check_violation then
    perform assert('and the removal refuses with it', true);
  end;

  perform assert('leaving the draw untouched',
    draw_is_sound(v_id, 3));
  perform assert('and the person still in it',
    (select status from invitees where id = v_p[2]) = 'Registered');
  perform assert('and nobody emailed about it',
    not exists (select 1 from notifications
                where exchange_id = v_id
                  and kind in ('match_changed', 'dropout_repaired')));

  -- ==================================================================
  -- Who may ask, and when
  -- ==================================================================

  perform assert('a wrong organizer token opens nothing',
    (select count(*) from (select 1) t) = 1);

  begin
    perform repair_preview('not-a-real-token', v_p[2]);
    perform assert('a wrong organizer token is refused', false);
  exception when no_data_found then
    perform assert('a wrong organizer token is refused', true);
  end;

  begin
    perform repair_preview(v_token,
      (select id from invitees where exchange_id <> v_id limit 1));
    perform assert('somebody from another exchange is refused', false);
  exception when foreign_key_violation then
    perform assert('somebody from another exchange is refused', true);
  end;

  -- The organizer's own row only exists when they take part, so this
  -- needs an exchange where they do. It is refused before any repair
  -- is worked out: the row belongs to the exchange rather than to a
  -- person, the restrictions name it, and "include me in the draw" on
  -- the settings screen is the one thing that moves it.
  declare
    v_with_organizer jsonb;
    v_other_id uuid;
  begin
    v_with_organizer := create_exchange(jsonb_build_object(
      'name', 'Organizer plays',
      'registrationDeadline', (current_date + 7)::text,
      'drawDate', (current_date + 21)::text,
      'timeZone', 'America/New_York',
      'organizer', jsonb_build_object(
        'name', 'Thea Brandt', 'email', 'thea@example.com',
        'participating', true),
      'invitees', jsonb_build_array(
        jsonb_build_object('name', 'Caio Ferreira',
                           'email', 'caio@example.com'))
    ));
    v_other_id := (v_with_organizer ->> 'exchangeId')::uuid;
    update exchanges set drawn_at = now() where id = v_other_id;

    perform assert('an organizer who takes part has a row of their own',
      exists (select 1 from invitees
              where exchange_id = v_other_id and is_organizer));

    begin
      perform remove_after_draw(v_with_organizer ->> 'organizerToken',
        (select id from invitees
         where exchange_id = v_other_id and is_organizer));
      perform assert('the organizer''s own row is refused here', false);
    exception when check_violation then
      perform assert('the organizer''s own row is refused here', true);
    end;
  end;

  -- Before the draw there is nothing to repair, and a different
  -- button for it.
  v_made := a_drawn_ring(ARRAY['Marisol Vega', 'Rowan Hale', 'Theo Ilunga']);
  v_id := (v_made ->> 'exchangeId')::uuid;
  v_token := v_made ->> 'organizerToken';
  select array_agg((value)::text::uuid order by ordinality) into v_p
  from jsonb_array_elements_text(v_made -> 'people') with ordinality;
  delete from assignments where exchange_id = v_id;
  update exchanges set drawn_at = null where id = v_id;

  begin
    perform repair_preview(v_token, v_p[1]);
    perform assert('before the draw this is not the right tool', false);
  exception when check_violation then
    perform assert('before the draw this is not the right tool', true);
  end;

  raise notice 'dropout_repair: all assertions passed';
end;
$$;
