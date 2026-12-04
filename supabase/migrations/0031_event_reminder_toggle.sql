-- 0031_event_reminder_toggle.sql
--
-- An organizer whose draw has already run could set an event date and
-- then had no way to switch on the reminder that goes with it.
--
-- remind_before_event_date defaults to false, correctly, so that the
-- hundreds of exchanges that predate 0028 do not start emailing about
-- events they never had. But update_exchange refuses every edit once
-- a draw exists, and set_event_date only ever touched the date, so a
-- drawn exchange had the field stuck off with nothing on any screen
-- able to reach it. The one exchange most likely to want an event
-- date is one that has already drawn, which is the whole reason
-- set_event_date exists, so this was a hole in the middle of it.
--
-- Two halves: the switch gets its own setter, and setting a date for
-- the first time turns it on, so the common path needs no second
-- step at all.
--
-- The reveal is deliberately not affected either way. It has never
-- been gated on this switch: nudging people to go shopping and asking
-- a giver whether they may be named are different questions, put to
-- different people, at opposite ends of the event.

create or replace function set_event_reminder(
  p_organizer_token text,
  p_wanted boolean
)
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

  update exchanges
  set remind_before_event_date = coalesce(p_wanted, false)
  where id = v_exchange_id;

  -- Switching it off should take back anything not yet sent, the way
  -- moving the date does. Switching it on queues nothing here;
  -- queue_due_notifications decides that, on its own schedule.
  if not coalesce(p_wanted, false) then
    delete from notifications
    where exchange_id = v_exchange_id
      and kind = 'event_reminder'
      and sent_at is null;
  end if;

  return jsonb_build_object('remindBeforeEventDate', coalesce(p_wanted, false));
end;
$$;

revoke all on function set_event_reminder(text, boolean) from public;
grant execute on function set_event_reminder(text, boolean) to anon;

-- --------------------------------------------------------------------
-- And setting a date for the first time switches it on
-- --------------------------------------------------------------------

create or replace function set_event_date(
  p_organizer_token text,
  p_event_date date
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_exchange_id uuid := exchange_for_organizer(p_organizer_token);
  v_draw date;
begin
  if v_exchange_id is null then
    raise exception 'No exchange for that link' using errcode = 'no_data_found';
  end if;

  select draw_date into v_draw from exchanges where id = v_exchange_id;

  if p_event_date is not null and p_event_date < v_draw then
    raise exception 'The event cannot be before the draw'
      using errcode = 'check_violation';
  end if;

  -- Turning the nudge on when a date arrives where there was none.
  --
  -- The column defaults to false so that exchanges predating 0028 do
  -- not start emailing about events they never had. That default is
  -- right once and wrong forever after: somebody who sits down and
  -- enters an event date wants the thing the date is for. The
  -- checkbox sits next to the field, so this is a starting position
  -- rather than a decision taken out of their hands - and it only
  -- applies the first time, never overriding a later no.
  update exchanges
  set event_date = p_event_date,
      remind_before_event_date = case
        when event_date is null and p_event_date is not null
          then true
        else remind_before_event_date
      end
  where id = v_exchange_id;

  -- A reminder queued against the old date is addressed to a plan
  -- that no longer exists. queue_due_notifications puts back whatever
  -- the new date calls for, and will not duplicate what already went.
  delete from notifications
  where exchange_id = v_exchange_id
    and kind = 'event_reminder'
    and sent_at is null;

  return jsonb_build_object('eventDate', p_event_date);
end;
$$;
