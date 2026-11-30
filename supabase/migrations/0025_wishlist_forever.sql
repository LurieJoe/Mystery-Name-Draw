-- 0025_wishlist_forever.sql
--
-- A wishlist you can't change isn't a wishlist.
--
-- register_participant has carried one gate since 0010_notifications.sql: if
-- registration is not open, the save is refused. That gate is right
-- for somebody joining the draw and wrong for everybody already in
-- it, because the same function is behind the Save button on a
-- registered person's own page. Nobody noticed until an exchange
-- actually had its registration closed and its draw run, which is
-- the first moment the two cases come apart.
--
-- Registration closes three ways - the deadline passes, the
-- organizer closes it, or the draw runs - and all three hit this.
-- The fix is the same for all three: let a registered row through.

create or replace function register_participant(
  p_invitee_token text,
  p_name text,
  p_wishlist text,
  p_preferences text
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_invitee invitees;
begin
  select * into v_invitee from invitees
  where id = invitee_for_token(p_invitee_token);

  if v_invitee.id is null then
    raise exception 'No invitation for that link' using errcode = 'no_data_found';
  end if;

  -- Closing registration stops new people getting into the draw. It
  -- was never meant to stop somebody who has already registered from
  -- going back and changing what they wrote, and that is exactly when
  -- they most want to: their own page tells them their wishlist can
  -- change right up to the draw, and the email telling their giver to
  -- go and read it lands at the very moment they think of one more
  -- thing. So the gate applies only to a row that has not registered.
  --
  -- A registered row falls through to the update below, where
  -- status and registered_at are already no-ops for it.
  if not registration_is_open(v_invitee.exchange_id)
     and v_invitee.status is distinct from 'Registered' then
    raise exception 'Registration has closed for this exchange'
      using errcode = 'check_violation';
  end if;

  update invitees
  set name = coalesce(nullif(trim(p_name), ''), name),
      wishlist = p_wishlist,
      preferences = p_preferences,
      status = 'Registered',
      registered_at = coalesce(registered_at, now())
  where id = v_invitee.id;

  return registration_view(p_invitee_token);
end;
$$;
