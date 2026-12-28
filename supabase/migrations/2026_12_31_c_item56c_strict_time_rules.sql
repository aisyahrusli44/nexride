-- ===========================================================================
-- Item 56c – Demo mode for time rules (hidden setting strict_time_rules)
--
-- app_settings is one row with columns (same pattern as trip_checks_enabled),
-- so the setting is a column, not a key/value row. No switch in any UI.
--
--   strict_time_rules = false (default, demo):
--     · Start Trip (On the Way) any time with 1+ accepted Passenger
--     · Mark No-show any time after Arrived (the app button was removed in
--       item 62; the server rule is still wrapped here)
--     · Booking stays open until the Driver taps Start Trip
--     · No auto-cancel of rides not started 1 hour after departure
--     · Driver Late (Cancel for Free / Report Driver No-show) any time
--       before the Driver taps Arrived
--     · No 30 min cancel cutoff and no late driver cancel (no reason needed,
--       no penalty)
--     · Single waiting Female Passenger: no auto-cancel at booking close;
--       at Start Trip (Arrived → Started), if she is still alone with a Male
--       Driver, her booking is cancelled for free (safety rule stays)
--     · Payment Overdue after 2 hours: off (reminders still sent)
--   strict_time_rules = true: the exact time rules as before.
--
-- Unchanged: Join Request 10 min, chat 24 h, licence / road tax expiry,
-- "3 No-shows in 30 days". Safe to run again.
-- ===========================================================================

alter table public.app_settings
  add column if not exists strict_time_rules boolean not null default false;

create or replace function public.strict_time_rules()
returns boolean
language sql stable security definer set search_path = public
as $$ select coalesce((select strict_time_rules from app_settings limit 1), false) $$;
grant execute on function public.strict_time_rules() to anon, authenticated;


-- Free cancel of a single waiting Female Passenger at Start Trip (demo mode).
create or replace function public.nx_gender_free_cancel(p_ride uuid)
returns int
language plpgsql security definer set search_path = public
as $$
declare
  b    record;
  v_n  int := 0;
  v_dr uuid := (select driver_id from rides where id = p_ride);
begin
  for b in
    select id, passenger_id from bookings
    where ride_id = p_ride and status::text = 'accepted' and gender_wait
  loop
    perform set_config('nexride.free_cancel', '1', true);
    update bookings set status = 'cancelled', gender_wait = false, fare_locked = 0 where id = b.id;
    perform set_config('nexride.free_cancel', '', true);
    update rides set available_seats = coalesce(available_seats, 0) + 1 where id = p_ride;
    v_n := v_n + 1;
    begin
      perform nx_notify(b.passenger_id, 'Booking Cancelled for Free',
        'No 2nd Female Passenger booked before the trip started, so your seat was cancelled for free. No penalty. Tap to see other rides.',
        'gender_cancel', b.id);
      perform nx_push(array[b.passenger_id], 'Booking Cancelled for Free',
        'No 2nd Female Passenger booked before the trip started. No penalty. Tap to see other rides.',
        'gender_cancel', 'booking', 'find_ride', p_ride::text, false, 'android');
      perform nx_notify(v_dr, 'Booking Cancelled (Gender Safety Rule)',
        'No 2nd Female Passenger booked before the trip started, so one Female Passenger''s seat was cancelled for free. No penalty for anyone.',
        'gender_cancel', b.id);
      perform log_activity('safety', 'Gender Safety Rule: free cancel at Start Trip (no 2nd Female Passenger)',
        'booking', b.id::text, jsonb_build_object('ride_id', p_ride), 'system');
    exception when others then null;
    end;
  end loop;
  return v_n;
end $$;
revoke all on function public.nx_gender_free_cancel(uuid) from public, anon, authenticated;

-- 1. Start Trip window + single waiting Female Passenger at Start Trip
create or replace function public.set_trip_status(p_ride uuid, p_status text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_order constant text[] := array['scheduled', 'on_the_way', 'arrived', 'started', 'completed'];
  r       rides%rowtype;
  v_cur   int;
  v_next  int;
  v_name  text;
  v_title text;
  v_body  text;
  v_route text;
  v_from  timestamptz;
  b       record;
begin
  select * into r from rides where id = p_ride for update;
  if not found then
    raise exception using message = 'This ride could not be found.', hint = 'nexride_user';
  end if;
  if r.driver_id is distinct from auth.uid() then
    raise exception using message = 'Only the driver of this ride can do this.', hint = 'nexride_user';
  end if;
  if r.trip_status in ('cancelled', 'expired') or r.status in ('cancelled', 'expired') then
    raise exception using message = 'This ride was cancelled or has expired.', hint = 'nexride_user';
  end if;

  v_cur  := coalesce(array_position(v_order, r.trip_status), 1);
  v_next := array_position(v_order, p_status);
  if v_next is null then
    raise exception using message = 'Something went wrong. Please try again.', hint = 'nexride_user';
  end if;
  if v_next = v_cur then
    return jsonb_build_object('trip_status', r.trip_status, 'changed', false);
  end if;
  if v_next <> v_cur + 1 then
    raise exception using
      message = 'This trip has already moved on. Pull down to refresh.', hint = 'nexride_user';
  end if;

  if p_status = 'on_the_way' then
    v_from := r.departure_time - interval '60 minutes';
    if strict_time_rules() and now() < v_from then
      raise exception using
        message = 'You can leave from '
                  || ltrim(to_char(v_from at time zone 'Asia/Kuala_Lumpur', 'HH12:MI AM'), '0')
                  || ' (60 min before Pickup).',
        hint = 'nexride_user';
    end if;
    -- Gender Safety Rule: a single waiting Female Passenger keeps her seat
    -- until booking closes (the cron then cancels it for free).
    if not exists (
      select 1 from bookings where ride_id = p_ride and status in ('accepted', 'completed')
    ) then
      raise exception using
        message = 'Accept a passenger before you start the trip.', hint = 'nexride_user';
    end if;

    if r.started_at is null then
      begin
        perform public.start_ride(p_ride_id => p_ride);
      exception when others then
        raise warning 'start_ride refused (%), starting here instead', sqlerrm;
      end;
    end if;
    update rides set trip_status   = 'on_the_way',
                     started_at    = coalesce(started_at, now()),
                     on_the_way_at = coalesce(on_the_way_at, now())
    where id = p_ride;

  elsif p_status = 'arrived' then
    update bookings set car_check = null, car_checked_at = null
    where ride_id = p_ride and status::text = 'accepted';
    update rides set trip_status = 'arrived', arrived_at = now() where id = p_ride;

  elsif p_status = 'started' then
    -- Gender Safety Rule: never start with a single waiting Female Passenger.
    if exists (select 1 from bookings where ride_id = p_ride and status::text = 'accepted'
               and gender_wait) then
      if strict_time_rules() then
        raise exception using
          message = 'A Female Passenger is waiting for a 2nd Female Passenger. You can start when one more books, or after booking closes.',
          hint = 'nexride_user';
      end if;
      -- Demo: still alone with a Male Driver at Start Trip -> free cancel.
      perform nx_gender_free_cancel(p_ride);
      if not exists (select 1 from bookings where ride_id = p_ride and status::text = 'accepted') then
        return jsonb_build_object('trip_status', r.trip_status, 'changed', false,
          'message', 'The single Female Passenger''s booking was cancelled for free (Gender Safety Rule). No Passengers are left, so the trip did not start.');
      end if;
    end if;
    if exists (select 1 from bookings where ride_id = p_ride and status::text = 'accepted'
               and car_check = 'wrong') then
      raise exception using
        message = 'A Passenger said this is not the right car. The trip can''t start. NexRide Admin was alerted.',
        hint = 'nexride_user';
    end if;
    if exists (select 1 from bookings where ride_id = p_ride and status::text = 'accepted'
               and car_check is distinct from 'correct') then
      raise exception using
        message = 'Start when everyone is in the car and has tapped Correct Car.',
        hint = 'nexride_user';
    end if;
    update rides set trip_status = 'started', started_at = now() where id = p_ride;

  elsif p_status = 'completed' then
    if r.status is distinct from 'completed' then
      begin
        perform public.complete_ride(p_ride_id => p_ride);
      exception when others then
        raise warning 'complete_ride refused (%), completing here instead', sqlerrm;
        update bookings set status = 'completed'
        where ride_id = p_ride and status = 'accepted';
        update rides set status = 'completed' where id = p_ride;
      end;
    end if;
    update rides set trip_status = 'completed',
                     completed_at = coalesce(completed_at, now())
    where id = p_ride;
  end if;

  begin
    v_name  := coalesce(nx_first_name(r.driver_id), 'Your driver');
    v_route := coalesce(nx_ride_route(p_ride), 'Your trip');
  exception when others then
    v_name  := 'Your driver';
    v_route := 'Your trip';
  end;
  v_title := case p_status
    when 'on_the_way' then v_name || ' is on the way'
    when 'arrived'    then v_name || ' has arrived'
    when 'started'    then 'Your trip has started'
    when 'completed'  then 'You''ve arrived'
  end;
  v_body := case p_status
    when 'on_the_way' then 'Pickup at ' || coalesce(r.pickup_location, 'your pickup') || '. Tap to track the car.'
    when 'arrived'    then 'Check the Car before you get in, then tap Correct Car.'
    when 'started'    then v_route || '. Tap to follow the trip.'
    when 'completed'  then 'Tap to pay and rate ' || v_name || '.'
  end;

  for b in
    select id, passenger_id from bookings
    where ride_id = p_ride and status in ('accepted', 'completed')
  loop
    begin
      perform nx_notify(b.passenger_id, v_title, v_body, 'trip_' || p_status, b.id);
    exception when others then
      raise warning 'set_trip_status notify failed: %', sqlerrm;
    end;
    begin
      perform nx_push(
        array[b.passenger_id], v_title, v_body,
        'trip_' || p_status, 'booking',
        case when p_status = 'completed' then 'arrived' else 'track' end,
        b.id::text, false, 'android'
      );
    exception when others then
      raise warning 'set_trip_status push failed: %', sqlerrm;
    end;
  end loop;

  return jsonb_build_object('trip_status', p_status, 'changed', true);
end;
$$;

grant execute on function public.set_trip_status(uuid, text) to authenticated;

-- 2. Mark No-show: 5 min after Pickup Time only in strict mode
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
  v_open   timestamptz;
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
    raise exception using message = 'Tap I''ve Arrived first.', hint = 'nexride_user';
  end if;
  v_open := greatest(r.arrived_at, r.departure_time) + interval '5 minutes';
  if strict_time_rules() and now() < v_open then
    v_wait := ceil(extract(epoch from (v_open - now())) / 60)::int;
    raise exception using
      message = 'Mark No-show opens 5 min after the Pickup Time ('
                || ltrim(to_char(r.departure_time at time zone 'Asia/Kuala_Lumpur', 'HH12:MI AM'), '0')
                || '), even if you arrived early. ' || v_wait || ' min left.',
      hint = 'nexride_user';
  end if;

  update bookings set status = 'no_show', no_show_at = now(), fare_locked = 0 where id = p_booking;

  v_name   := coalesce((select full_name from profiles where id = b.passenger_id), 'Passenger');
  v_driver := split_part(coalesce((select full_name from profiles where id = r.driver_id), 'Your driver'), ' ', 1);

  begin
    perform nx_notify(b.passenger_id, 'Marked as No-show',
      v_driver || ' waited at the pickup and marked you as a No-show. No fare is charged. 3 No-shows in 30 days lead to a warning.',
      'no_show', p_booking::text);
    perform nx_push(array[b.passenger_id], 'Marked as No-show',
      v_driver || ' waited at the pickup. No fare is charged.',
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

revoke all on function public.mark_no_show(uuid) from public, anon, authenticated;   -- item 62: button removed

-- 3. Passenger 30 min cancel cutoff only in strict mode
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
  if coalesce(current_setting('nexride.free_cancel', true), '') = '1' then
    return new;   -- Cancel for Free (late Driver)
  end if;
  if auth.uid() is null or auth.uid() <> new.passenger_id then
    return new;
  end if;
  select r.departure_time, split_part(coalesce(p.full_name, 'the driver'), ' ', 1)
  into v_dep, v_driver
  from rides r left join profiles p on p.id = r.driver_id
  where r.id = new.ride_id;
  if strict_time_rules() and v_dep is not null and now() > v_dep - interval '30 minutes' then
    raise exception using
      message = 'You can''t cancel within 30 minutes of pickup. Chat ' || v_driver || ' instead.',
      hint = 'nexride_user';
  end if;
  return new;
end $$;


-- 4. Driver Late actions: 15 min after Pickup Time only in strict mode
create or replace function public.driver_late_action(p_booking uuid, p_action text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  b bookings%rowtype;
  r rides%rowtype;
  v_name text;
  v_count int;
begin
  select * into b from bookings where id = p_booking for update;
  if not found or b.passenger_id <> auth.uid() then
    raise exception using message = 'This booking could not be found.', hint = 'nexride_user';
  end if;
  if b.status::text <> 'accepted' then
    raise exception using message = 'This booking is no longer active.', hint = 'nexride_user';
  end if;
  select * into r from rides where id = b.ride_id for update;
  if coalesce(r.trip_status, 'scheduled') not in ('scheduled', 'on_the_way') then
    raise exception using message = 'Your Driver has already arrived.', hint = 'nexride_user';
  end if;
  if strict_time_rules() and now() < r.departure_time + interval '15 minutes' then
    raise exception using message = 'This opens 15 min after the Pickup Time.', hint = 'nexride_user';
  end if;
  if p_action not in ('cancel', 'report') then
    raise exception using message = 'Something went wrong. Please try again.', hint = 'nexride_user';
  end if;

  perform set_config('nexride.free_cancel', '1', true);
  update bookings set status = 'cancelled', fare_locked = 0, gender_wait = false,
                      driver_no_show = (p_action = 'report')
  where id = p_booking;
  update rides set available_seats = coalesce(available_seats, 0) + 1 where id = r.id;
  perform set_config('nexride.free_cancel', '', true);

  v_name := coalesce(nx_first_name(auth.uid()), 'A Passenger');
  if p_action = 'report' then
    insert into reports (reporter_id, reported_user_id, ride_id, booking_id, category, details)
    values (auth.uid(), r.driver_id, r.id, p_booking, 'other',
            'Driver No-show: The Driver had not arrived 15 min after the Pickup Time. No fare charged.');
    select count(distinct bk.ride_id) into v_count
    from bookings bk join rides rd on rd.id = bk.ride_id
    where rd.driver_id = r.driver_id and bk.driver_no_show
      and rd.departure_time > now() - interval '30 days';
    if v_count >= 3 then
      perform nx_auto_warning(r.driver_id, '3 Driver No-shows in 30 days');
    end if;
    perform log_activity('trip', 'Reported Driver No-show', 'booking', p_booking::text,
                         jsonb_build_object('ride_id', r.id, 'driver_no_shows_30d', v_count), 'passenger');
  else
    perform log_activity('trip', 'Cancelled for Free (Driver late)', 'booking', p_booking::text,
                         jsonb_build_object('ride_id', r.id), 'passenger');
  end if;
  begin
    perform nx_push(array[r.driver_id],
      case when p_action = 'report' then 'Driver No-show Reported' else 'Booking Cancelled' end,
      v_name || case when p_action = 'report'
                     then ' reported that you did not arrive. NexRide Admin will review it.'
                     else ' cancelled because you were more than 15 min late.' end,
      'booking_cancelled', 'booking', 'driver_ride', r.id::text, false, 'android');
  exception when others then null;
  end;
  return jsonb_build_object('ok', true, 'action', p_action);
end $$;

-- 5. Late driver cancel (reason + penalty) only in strict mode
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
  if strict_time_rules() and new.departure_time is not null
     and now() > new.departure_time - interval '30 minutes'
     and nx_ride_pax(new.id) > 0
     and coalesce(btrim(current_setting('nexride.cancel_reason', true)), '') = '' then
    raise exception using
      message = 'Cancelling within 30 minutes of departure needs a reason.',
      hint = 'nexride_user';
  end if;
  return new;
end $$;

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
  v_late := strict_time_rules() and r.departure_time is not null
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


-- 6. Single waiting Female Passenger auto-cancel at booking close: strict only
create or replace function public.nx_gender_tick()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  b record;
  v_n int := 0;
begin
  if not strict_time_rules() then
    return jsonb_build_object('gender_cancelled', 0);   -- demo: handled at Start Trip
  end if;
  for b in
    select bk.id, bk.passenger_id, bk.ride_id
    from bookings bk join rides r on r.id = bk.ride_id
    where bk.gender_wait and bk.status::text = 'accepted'
      and now() >= r.departure_time - interval '10 minutes'
  loop
    update bookings set status = 'cancelled', gender_wait = false, fare_locked = 0 where id = b.id;
    update rides set available_seats = coalesce(available_seats, 0) + 1 where id = b.ride_id;
    v_n := v_n + 1;
    begin
      perform nx_notify(b.passenger_id, 'Booking Cancelled for Free',
        'No 2nd Female Passenger booked before booking closed, so your seat was cancelled for free. No penalty. Tap to see other rides.',
        'gender_cancel', b.id);
      perform nx_push(array[b.passenger_id], 'Booking Cancelled for Free',
        'No 2nd Female Passenger booked in time. No penalty. Tap to see other rides.',
        'gender_cancel', 'booking', 'find_ride', b.ride_id::text, false, 'android');
      perform nx_notify((select driver_id from rides where id = b.ride_id),
        'Booking Cancelled (Gender Safety Rule)',
        'No 2nd Female Passenger booked before booking closed, so one Female Passenger''s seat was cancelled for free. No penalty for anyone.',
        'gender_cancel', b.id);
      perform nx_push(array[(select driver_id from rides where id = b.ride_id)],
        'Booking Cancelled (Gender Safety Rule)',
        'No 2nd Female Passenger booked in time. Her seat was cancelled for free.',
        'gender_cancel', 'booking', 'activity', b.ride_id::text, false, 'android');
      perform log_activity('safety', 'Gender Safety Rule: free cancel (no 2nd Female Passenger)',
        'booking', b.id::text, jsonb_build_object('ride_id', b.ride_id), 'system');
    exception when others then null;
    end;
  end loop;
  return jsonb_build_object('gender_cancelled', v_n);
end $$;
revoke all on function public.nx_gender_tick() from public, anon, authenticated;

-- 7. Payment Overdue after 2 hours: strict only (reminders always)
create or replace function public.nx_payment_tick()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  b         record;
  v_name    text;
  v_amt     text;
  v_sent    int := 0;
  v_overdue int := 0;
begin
  for b in
    select bk.id, bk.passenger_id, bk.pay_reminders, r.driver_id,
           coalesce(bk.fare_locked, r.fare) as amount,
           coalesce(r.completed_at, now()) as done_at
    from bookings bk
    join rides r on r.id = bk.ride_id
    where r.trip_status = 'completed'
      and bk.status::text in ('accepted', 'completed')
      and coalesce(bk.payment_status::text, 'unpaid') = 'unpaid'
      and r.completed_at > now() - interval '3 days'
  loop
    v_name := coalesce(nx_first_name(b.driver_id), 'your driver');
    v_amt  := 'RM ' || to_char(b.amount, 'FM999990.00');

    if strict_time_rules() and now() >= b.done_at + interval '2 hours' then
      update bookings set payment_status = 'overdue', overdue_at = now(), pay_reminders = 4
      where id = b.id;
      v_overdue := v_overdue + 1;
      begin
        perform nx_notify(b.passenger_id, 'Payment Overdue',
          'Your ' || v_amt || ' to ' || v_name || ' is overdue. You can''t book new rides until you pay.',
          'payment_overdue', b.id);
        perform nx_push(array[b.passenger_id], 'Payment Overdue',
          'Your ' || v_amt || ' to ' || v_name || ' is overdue. Pay now to keep booking rides.',
          'payment_overdue', 'booking', 'arrived', b.id::text, false, 'android');
        perform nx_notify(b.driver_id, 'Passenger Payment Overdue',
          coalesce(nx_first_name(b.passenger_id), 'A passenger') || ' has not paid ' || v_amt
          || '. You can Report Payment Issue in Trip Completed.', 'payment_overdue', b.id);
        perform log_activity('payment',
          'Payment overdue: ' || coalesce(nx_first_name(b.passenger_id), 'Passenger') || ' owes '
          || v_amt || ' to ' || v_name, 'booking', b.id::text,
          jsonb_build_object('amount', b.amount, 'passenger_id', b.passenger_id, 'driver_id', b.driver_id));
      exception when others then
        raise warning 'overdue notify failed: %', sqlerrm;
      end;

    elsif (b.pay_reminders < 2 and now() >= b.done_at + interval '30 minutes')
       or (b.pay_reminders < 3 and now() >= b.done_at + interval '1 hour') then
      update bookings
      set pay_reminders = case when now() >= b.done_at + interval '1 hour' then 3 else 2 end
      where id = b.id;
      v_sent := v_sent + 1;
      begin
        perform nx_push(array[b.passenger_id], 'Pay ' || v_amt || ' to ' || v_name || ' now',
          case when now() >= b.done_at + interval '1 hour'
               then 'Last reminder: unpaid fares become Overdue after 2 hours.'
               else 'Your trip has ended. Tap to pay by DuitNow QR or Cash.' end,
          'payment_reminder', 'booking', 'arrived', b.id::text, false, 'android');
      exception when others then
        raise warning 'reminder push failed: %', sqlerrm;
      end;
    end if;
  end loop;

  return jsonb_build_object('pay_reminders_sent', v_sent, 'payments_overdue', v_overdue);
end $$;

revoke all on function public.nx_payment_tick() from public, anon, authenticated;

-- 8. Auto-cancel of rides not started 1 hour after departure: strict only
create or replace function public.nx_expire_stale_base()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  rec record;
  p record;
  n_a int := 0;  -- pending bookings expired
  n_b int := 0;  -- ride requests expired
  n_c int := 0;  -- rides expired (no one booked)
  n_d int := 0;  -- rides cancelled (didn't start)
begin
  -- a) Booking request still pending when the ride has left -> expired.
  for rec in
    update bookings b
    set status = 'expired', cancel_reason = 'driver_no_response'
    from rides r
    where b.ride_id = r.id
      and b.status = 'pending'
      and r.departure_time < now()
    returning b.id, b.passenger_id, r.pickup_location, r.destination, r.departure_time
  loop
    perform nx_notify(
      rec.passenger_id,
      'Request expired',
      format('Your request for %s → %s (%s) expired. The driver didn''t respond in time.',
             rec.pickup_location, rec.destination, nx_kl_time(rec.departure_time)),
      'booking_expired',
      rec.id
    );
    n_a := n_a + 1;
  end loop;

  -- b) Ride request still open when its time has passed -> expired.
  for rec in
    update ride_requests q
    set status = 'expired'
    where q.status = 'open'
      and ((q.travel_date + q.departure_time) at time zone 'Asia/Kuala_Lumpur') < now()
    returning q.id, q.passenger_id, q.pickup_location_id, q.destination_location_id,
              ((q.travel_date + q.departure_time) at time zone 'Asia/Kuala_Lumpur') as at
  loop
    perform nx_notify(
      rec.passenger_id,
      'Ride request expired',
      format('Your ride request for %s → %s (%s) expired. No driver offered this ride.',
             coalesce((select location_name from campus_locations where id = rec.pickup_location_id), 'Pickup'),
             coalesce((select location_name from campus_locations where id = rec.destination_location_id), 'Destination'),
             nx_kl_time(rec.at)),
      'request_expired',
      null
    );
    n_b := n_b + 1;
  end loop;

  -- c) Ride with no accepted passengers, not started, 30 min after
  --    departure -> expired.
  for rec in
    update rides r
    set status = 'expired'
    where r.status in ('available', 'full')
      and r.started_at is null
      and r.completed_at is null
      and r.departure_time + interval '30 minutes' < now()
      and not exists (
        select 1 from bookings b where b.ride_id = r.id and b.status = 'accepted'
      )
    returning r.id, r.driver_id, r.pickup_location, r.destination, r.departure_time
  loop
    perform nx_notify(
      rec.driver_id,
      'Ride expired',
      format('Your ride %s → %s (%s) expired because no one booked it.',
             rec.pickup_location, rec.destination, nx_kl_time(rec.departure_time)),
      'ride_expired',
      null
    );
    n_c := n_c + 1;
  end loop;

  -- d) Ride with accepted passengers that never started, 1 hour after
  --    departure -> cancelled; its accepted/pending bookings -> cancelled.
  for rec in
    update rides r
    set status = 'cancelled', cancel_reason = 'auto_not_started'
    where r.status in ('available', 'full')
      and r.started_at is null
      and r.completed_at is null
      and r.departure_time + interval '1 hour' < now()
      and public.strict_time_rules()
      and exists (
        select 1 from bookings b where b.ride_id = r.id and b.status = 'accepted'
      )
    returning r.id, r.driver_id, r.pickup_location, r.destination, r.departure_time
  loop
    perform nx_notify(
      rec.driver_id,
      'Ride cancelled',
      format('Your ride %s → %s (%s) was cancelled automatically because it didn''t start.',
             rec.pickup_location, rec.destination, nx_kl_time(rec.departure_time)),
      'ride_cancelled',
      null
    );
    for p in
      update bookings b
      set status = 'cancelled', cancel_reason = 'auto_ride_not_started'
      where b.ride_id = rec.id and b.status in ('accepted', 'pending')
      returning b.id, b.passenger_id
    loop
      perform nx_notify(
        p.passenger_id,
        'Ride cancelled',
        format('Your ride %s → %s (%s) was cancelled automatically because it didn''t start.',
               rec.pickup_location, rec.destination, nx_kl_time(rec.departure_time)),
        'ride_cancelled',
        p.id
      );
    end loop;
    n_d := n_d + 1;
  end loop;

  return jsonb_build_object(
    'bookings_expired', n_a,
    'requests_expired', n_b,
    'rides_expired', n_c,
    'rides_cancelled', n_d,
    'ran_at', nx_kl_time(now())
  );
end;
$$;

revoke all on function public.nx_expire_stale_base() from public, anon, authenticated;

-- 9. Rides Passing By: booking closes 10 min before only in strict mode
create or replace function public.search_rides_along(p_pickup text, p_dropoff text)
returns table (
  ride_id         uuid,
  driver_id       uuid,
  driver_name     text,
  pickup_location text,
  destination     text,
  departure_time  timestamptz,
  available_seats integer,
  passengers      integer,
  own_km          numeric,
  join_fare       numeric,
  pickup_off_m    integer,
  dropoff_off_m   integer,
  join_at         timestamptz,
  women_only      boolean
)
language plpgsql stable security definer set search_path = public
as $$
declare
  a record;
  b record;
  r record;
  ha record;
  hb record;
  v_pts jsonb;
  v_km numeric;
  v_fare numeric;
begin
  select * into a from nx_place(p_pickup);
  select * into b from nx_place(p_dropoff);
  if a.id is null or b.id is null or a.lat is null or b.lat is null then
    return;
  end if;
  for r in
    select rd.* from rides rd
    where coalesce(rd.accept_along_route, true)
      and coalesce(rd.status::text, '') = 'available'
      and coalesce(rd.trip_status, 'scheduled') = 'scheduled'
      and coalesce(rd.available_seats, 0) > 0
      and (not strict_time_rules() or rd.departure_time > now() + interval '10 minutes')
      and rd.driver_id <> auth.uid()
      and not (rd.pickup_location_id::text = p_pickup and rd.destination_location_id::text = p_dropoff)
  loop
    if nx_gender_block(r.id, auth.uid()) is not null then continue; end if;
    v_pts := nx_ride_points(r.id);
    if v_pts is null then continue; end if;
    select * into ha from nx_route_hit_idx(v_pts, a.lat, a.lng);
    select * into hb from nx_route_hit_idx(v_pts, b.lat, b.lng);
    if ha.off_m is null or hb.off_m is null or ha.off_m > 500 or hb.off_m > 500
       or hb.along_m <= ha.along_m then
      continue;
    end if;
    v_km := round(((hb.along_m - ha.along_m) / 1000)::numeric, 2);
    -- My own segment fare (my Pickup → my Drop), shared by route segment.
    v_fare := null;
    begin
      v_fare := nx_seg_quote(r.id, nx_route_km(r.id, ha.along_m), nx_route_km(r.id, hb.along_m));
    exception when others then
      v_fare := null;
    end;
    ride_id := r.id;
    driver_id := r.driver_id;
    driver_name := (select full_name from profiles where id = r.driver_id);
    pickup_location := r.pickup_location;
    destination := r.destination;
    departure_time := r.departure_time;
    available_seats := r.available_seats;
    passengers := nx_ride_pax(r.id);
    own_km := v_km;
    join_fare := coalesce(v_fare, nx_share(nx_trip_fare(v_km), nx_ride_pax(r.id) + 1));
    pickup_off_m := round(ha.off_m)::int;
    dropoff_off_m := round(hb.off_m)::int;
    join_at := r.departure_time + make_interval(secs => ha.along_m / 8.33);   -- 30 km/h
    women_only := coalesce(r.women_only, false);
    return next;
  end loop;
end $$;

-- 10. Ride Details pink box: no booking close time in demo mode
create or replace function public.ride_gender_info(p_ride uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  r rides%rowtype;
  v_f int;
begin
  select * into r from rides where id = p_ride;
  if not found then return null; end if;
  select count(*) into v_f from bookings b
  where b.ride_id = p_ride and b.status::text = 'accepted' and nx_gender_of(b.passenger_id) = 'female';
  return jsonb_build_object(
    'driver_gender', nx_gender_of(r.driver_id),
    'my_gender', nx_gender_of(auth.uid()),
    'female_passengers', v_f,
    'booking_closes_at', case when strict_time_rules() then r.departure_time - interval '10 minutes' end,
    'my_wait', exists (select 1 from bookings where ride_id = p_ride and passenger_id = auth.uid()
                       and status::text = 'accepted' and gender_wait)
  );
end $$;

notify pgrst, 'reload schema';

-- Turn the exact time rules ON later:
--   update public.app_settings set strict_time_rules = true;
