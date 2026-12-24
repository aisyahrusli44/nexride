-- ===========================================================================
-- NexRide, item 52 · Part 7: CANCEL CUTOFF + NO-SHOW
--
--   Passenger: an accepted booking can be cancelled only until 30 min before
--     pickup. Later → red "You can't cancel within 30 minutes of pickup.
--     Chat <driver> instead." (pending requests can always be withdrawn).
--   Driver: driver_cancel_ride(p_ride, p_reason). Until 30 min before
--     departure no reason is needed. Later = late driver cancel: a reason is
--     required, every passenger gets a push with it, and 3 late cancels in
--     30 days → automatic Warning.
--   No-show: mark_no_show(p_booking), only after Arrived + 5 min waiting.
--     Booking 'no_show', no fare, no commission (take_commission already
--     counts only accepted / completed), push the passenger; 3 No-shows in
--     30 days → automatic Warning. The others' share is recalculated only if
--     it goes down (Part 1 keeps the lower locked fare).
--   trip_passengers(): adds fare_locked + booking_status and lists no-show
--     bookings for the driver.
--
-- Needs Parts 1–6 and 2026_12_14_trip_flow.sql. Run once. Safe to run again.
-- ===========================================================================

select public.nx_allow_value('bookings', 'status', 'no_show');

alter table public.bookings add column if not exists no_show_at     timestamptz;
alter table public.rides    add column if not exists cancel_reason  text;
alter table public.rides    add column if not exists late_cancel    boolean not null default false;
alter table public.rides    add column if not exists cancelled_at   timestamptz;


-- ===========================================================================
-- 1. Passenger cancel cutoff (trigger: works for every cancel path)
-- ===========================================================================
create or replace function public._nx_passenger_cancel_cutoff()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_dep    timestamptz;
  v_driver text;
begin
  if new.status::text <> 'cancelled' or old.status::text <> 'accepted' then
    return new;
  end if;
  -- Only the passenger themselves (driver / admin / system cancels go on).
  if auth.uid() is null or auth.uid() <> new.passenger_id then
    return new;
  end if;
  select r.departure_time, split_part(coalesce(p.full_name, 'the driver'), ' ', 1)
  into v_dep, v_driver
  from rides r left join profiles p on p.id = r.driver_id
  where r.id = new.ride_id;
  if v_dep is not null and now() > v_dep - interval '30 minutes' then
    raise exception using
      message = 'You can''t cancel within 30 minutes of pickup. Chat ' || v_driver || ' instead.',
      hint = 'nexride_user';
  end if;
  return new;
end $$;

drop trigger if exists nx_passenger_cancel_cutoff on public.bookings;
create trigger nx_passenger_cancel_cutoff
  before update of status on public.bookings
  for each row execute function public._nx_passenger_cancel_cutoff();


-- ===========================================================================
-- 2. Driver cancel: reason needed within 30 min of departure
-- ===========================================================================
create or replace function public._nx_driver_cancel_cutoff()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if new.status::text <> 'cancelled' or old.status::text = 'cancelled' then
    return new;
  end if;
  if auth.uid() is null or auth.uid() <> new.driver_id then
    return new;   -- system expiry / admin
  end if;
  if new.departure_time is not null
     and now() > new.departure_time - interval '30 minutes'
     and nx_ride_pax(new.id) > 0
     and coalesce(btrim(current_setting('nexride.cancel_reason', true)), '') = '' then
    raise exception using
      message = 'Cancelling within 30 minutes of departure needs a reason.',
      hint = 'nexride_user';
  end if;
  return new;
end $$;

drop trigger if exists nx_driver_cancel_cutoff on public.rides;
create trigger nx_driver_cancel_cutoff
  before update of status on public.rides
  for each row execute function public._nx_driver_cancel_cutoff();

create or replace function public.driver_cancel_ride(p_ride uuid, p_reason text default null)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  r        rides%rowtype;
  v_reason text := nullif(btrim(coalesce(p_reason, '')), '');
  v_late   boolean;
  v_pax    uuid[];
  v_name   text;
  v_count  int;
begin
  select * into r from rides where id = p_ride;
  if not found or r.driver_id <> auth.uid() then
    raise exception using message = 'This ride could not be found.', hint = 'nexride_user';
  end if;
  if r.status::text = 'cancelled' then
    return jsonb_build_object('late', false);
  end if;
  if coalesce(r.trip_status, 'scheduled') not in ('scheduled') then
    raise exception using message = 'This trip has already started. End it instead.', hint = 'nexride_user';
  end if;

  select array_agg(passenger_id) into v_pax from bookings
  where ride_id = p_ride and status::text = 'accepted';
  v_late := r.departure_time is not null
            and now() > r.departure_time - interval '30 minutes'
            and coalesce(array_length(v_pax, 1), 0) > 0;
  if v_late and v_reason is null then
    raise exception using message = 'Cancelling within 30 minutes of departure needs a reason.',
                          hint = 'nexride_user';
  end if;

  perform set_config('nexride.cancel_reason', coalesce(v_reason, ''), true);
  update rides set cancel_reason = v_reason, late_cancel = v_late, cancelled_at = now() where id = p_ride;
  -- The existing cancel (frees bookings, tells passengers).
  perform cancel_driver_ride(p_ride);

  v_name := split_part(coalesce((select full_name from profiles where id = auth.uid()), 'Your driver'), ' ', 1);

  if v_late then
    begin
      perform nx_push(v_pax, v_name || ' Cancelled Your Ride',
                      'Reason: ' || v_reason || '. Find another ride or post a ride request.',
                      'ride_cancelled', 'booking', 'bookings', p_ride::text, true, null);
    exception when others then null;
    end;
    begin
      perform log_activity('trip', 'Late cancel by ' || v_name || ' · ' || v_reason,
                           'ride', p_ride::text, jsonb_build_object('passengers', array_length(v_pax, 1)),
                           'driver');
    exception when others then null;
    end;
    select count(*) into v_count from rides
    where driver_id = auth.uid() and late_cancel and status::text = 'cancelled'
      and cancelled_at > now() - interval '30 days';
    if v_count >= 3 then
      perform nx_auto_warning(auth.uid(), '3 late ride cancels in 30 days');
    end if;
  else
    begin
      perform log_activity('trip', 'Cancelled ride' || coalesce(' · ' || v_reason, ''),
                           'ride', p_ride::text, '{}'::jsonb, 'driver');
    exception when others then null;
    end;
  end if;

  return jsonb_build_object('late', v_late);
end $$;

revoke all on function public.driver_cancel_ride(uuid, text) from public, anon;
grant execute on function public.driver_cancel_ride(uuid, text) to authenticated;


-- ===========================================================================
-- 3. No-show
-- ===========================================================================
create or replace function public.mark_no_show(p_booking uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  b        bookings%rowtype;
  r        rides%rowtype;
  v_name   text;
  v_driver text;
  v_count  int;
  v_wait   int;
begin
  select * into b from bookings where id = p_booking for update;
  if not found then
    raise exception using message = 'This booking could not be found.', hint = 'nexride_user';
  end if;
  select * into r from rides where id = b.ride_id;
  if r.driver_id <> auth.uid() then
    raise exception using message = 'Only the driver of this ride can do this.', hint = 'nexride_user';
  end if;
  if b.status::text = 'no_show' then
    return jsonb_build_object('ok', true);
  end if;
  if b.status::text <> 'accepted' then
    raise exception using message = 'This passenger is not on the ride.', hint = 'nexride_user';
  end if;
  if r.trip_status not in ('arrived', 'started') or r.arrived_at is null then
    raise exception using message = 'Tap I''ve Arrived first, then wait 5 minutes.', hint = 'nexride_user';
  end if;
  if now() < r.arrived_at + interval '5 minutes' then
    v_wait := ceil(extract(epoch from (r.arrived_at + interval '5 minutes' - now())) / 60)::int;
    raise exception using
      message = 'Wait ' || v_wait || ' more min' || case when v_wait = 1 then '' else 's' end
                || ' before marking a No-show.',
      hint = 'nexride_user';
  end if;

  update bookings set status = 'no_show', no_show_at = now(), fare_locked = 0 where id = p_booking;

  v_name   := coalesce((select full_name from profiles where id = b.passenger_id), 'Passenger');
  v_driver := split_part(coalesce((select full_name from profiles where id = r.driver_id), 'Your driver'), ' ', 1);

  begin
    perform nx_notify(b.passenger_id, 'Marked as No-show',
      v_driver || ' waited 5 minutes at the pickup and marked you as a No-show. No fare is charged. 3 No-shows in 30 days lead to a warning.',
      'no_show', p_booking::text);
    perform nx_push(array[b.passenger_id], 'Marked as No-show',
      v_driver || ' waited 5 minutes at the pickup. No fare is charged.',
      'no_show', 'booking', 'bookings', p_booking::text, false, null);
  exception when others then null;
  end;
  begin
    perform log_activity('trip', 'Marked ' || v_name || ' as No-show', 'booking', p_booking::text,
                         jsonb_build_object('ride_id', r.id), 'driver');
  exception when others then null;
  end;

  select count(*) into v_count from bookings
  where passenger_id = b.passenger_id and status::text = 'no_show'
    and coalesce(no_show_at, created_at) > now() - interval '30 days';
  if v_count >= 3 then
    perform nx_auto_warning(b.passenger_id, '3 No-shows in 30 days');
  end if;

  return jsonb_build_object('ok', true, 'name', v_name, 'no_shows_30d', v_count);
end $$;

revoke all on function public.mark_no_show(uuid) from public, anon;
grant execute on function public.mark_no_show(uuid) to authenticated;


-- ===========================================================================
-- 4. trip_passengers: + fare_locked, booking_status, no-shows for the driver
-- ===========================================================================
create or replace function public.trip_passengers(p_ride uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  v_driver boolean := public.nx_is_driver_of(p_ride);
begin
  if not v_driver and not public.nx_is_accepted_passenger_of(p_ride) then
    raise exception 'You are not on this ride.';
  end if;

  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'booking_id',     b.id,
      'passenger_id',   b.passenger_id,
      'name',           coalesce(p.full_name, 'Passenger'),
      'avatar_url',     p.avatar_url,
      'gender',         p.gender,
      'is_me',          b.passenger_id = auth.uid(),
      'booking_status', b.status::text,
      'fare_locked',    case when v_driver or b.passenger_id = auth.uid() then b.fare_locked end,
      'payment_status', case when v_driver or b.passenger_id = auth.uid() then b.payment_status end,
      'payment_method', case when v_driver or b.passenger_id = auth.uid() then b.payment_method end,
      'payment_proof_path', case when v_driver then b.payment_proof_path end
    ) order by b.created_at)
    from bookings b
    left join profiles p on p.id = b.passenger_id
    where b.ride_id = p_ride
      and (b.status::text in ('accepted', 'completed')
           or (v_driver and b.status::text = 'no_show'))
  ), '[]'::jsonb);
end;
$$;

revoke all on function public.trip_passengers(uuid) from public, anon;
grant execute on function public.trip_passengers(uuid) to authenticated;

grant execute on function public.driver_cancel_ride(uuid, text) to authenticated;
grant execute on function public.mark_no_show(uuid) to authenticated;
notify pgrst, 'reload schema';
