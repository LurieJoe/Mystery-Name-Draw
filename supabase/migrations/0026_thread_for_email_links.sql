-- 0026_thread_for_email_links.sql
--
-- Messaging has never worked for anybody who arrived from an email.
--
-- A token can live in two places. invitees.invitee_token_hash holds
-- the one create_exchange mints, and invitee_tokens holds the
-- email_link tokens the outbox mints fresh for every message it
-- sends. invitee_for_token looks in both, which is why registering,
-- the wishlist, restrictions, reminders, and the assignment all work
-- from a link in an email.
--
-- thread_for looked only in the first. So my_thread passed its own
-- identity check through invitee_for_token, then called thread_for,
-- got nothing back, and reported the thread simply unavailable - the
-- same answer it gives before a draw. No error, anywhere. The
-- Messages section renders only when a thread is available, so it
-- never appeared, and send_message refused for the same reason.
--
-- Every link in every email we send carries an email_link token, so
-- this is everybody. The test suite missed it because the messaging
-- tests use the tokens create_exchange hands back, which are the one
-- kind of token real users never hold.
--
-- Resolving through invitee_for_token is the whole fix. It also drops
-- this function's own need for token_hash, and with it the reason it
-- ever reached outside the public schema.

create or replace function thread_for(p_invitee_token text, p_as text)
returns assignments
language sql
stable
set search_path = public, pg_temp
as $$
  with me as (select invitee_for_token(p_invitee_token) as id)
  select a.*
  from assignments a, me
  where me.id is not null
    and ((p_as = 'giver' and a.giver_id = me.id)
      or (p_as = 'receiver' and a.receiver_id = me.id));
$$;
