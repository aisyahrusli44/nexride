-- ===========================================================================
-- Item 54 · File B · Trip timing, Check the Car, late Driver / Driver No-show,
-- private chat.  Run after File A.  Safe to run again.
--
-- New columns: bookings.car_check, bookings.car_checked_at,
--              bookings.driver_no_show, messages.hidden_flag
-- New table:   message_originals (admin only)
-- ===========================================================================


-- ===========================================================================
-- 1. Columns
-- ===========================================================================
alter table public.bookings add column if not exists car_check text
  check (car_check in ('correct', 'wrong'));
alter table public.bookings add column if not exists car_checked_at timestamptz;
alter table public.bookings add column if not exists driver_no_show boolean not null default false;


-- ===========================================================================
-- 2. set_trip_status: leave from 60 min before Pickup; Start Trip only when
--    every Passenger (not No-show) tapped Correct Car.
-- ===========================================================================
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
    if now() < v_from then
      raise exception using
        message = 'You can leave from '
                  || ltrim(to_char(v_from at time zone 'Asia/Kuala_Lumpur', 'HH12:MI AM'), '0')
                  || ' (60 min before Pickup).',
        hint = 'nexride_user';
    end if;
    -- Gender Safety Rule: a single waiting Female Passenger can't ride alone
    -- with a Male Driver → free cancel now.
    for b in select id, passenger_id from bookings
             where ride_id = p_ride and status::text = 'accepted' and gender_wait
    loop
      update bookings set status = 'cancelled', gender_wait = false, fare_locked = 0 where id = b.id;
      update rides set available_seats = coalesce(available_seats, 0) + 1 where id = p_ride;
      begin
        perform nx_notify(b.passenger_id, 'Booking Cancelled for Free',
          'No 2nd Female Passenger booked, so your seat was cancelled for free. No penalty. Tap to see other rides.',
          'gender_cancel', b.id);
        perform nx_push(array[b.passenger_id], 'Booking Cancelled for Free',
          'No 2nd Female Passenger booked. No penalty. Tap to see other rides.',
          'gender_cancel', 'booking', 'find_ride', p_ride::text, false, 'android');
      exception when others then null;
      end;
    end loop;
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

revoke all on function public.set_trip_status(uuid, text) from public, anon;
grant execute on function public.set_trip_status(uuid, text) to authenticated;


-- ===========================================================================
-- 3. Check the Car (Passenger, after the Driver taps Arrived)
-- ===========================================================================
create or replace function public.confirm_car(p_booking uuid, p_ok boolean)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  b bookings%rowtype;
  r rides%rowtype;
  v_name text;
  v_car  text;
begin
  select * into b from bookings where id = p_booking for update;
  if not found or b.passenger_id <> auth.uid() then
    raise exception using message = 'This booking could not be found.', hint = 'nexride_user';
  end if;
  select * into r from rides where id = b.ride_id;
  if r.trip_status <> 'arrived' then
    raise exception using message = 'Check the Car when your Driver has arrived.', hint = 'nexride_user';
  end if;

  update bookings set car_check = case when p_ok then 'correct' else 'wrong' end, car_checked_at = now()
  where id = p_booking;

  v_name := coalesce(nx_first_name(auth.uid()), 'A Passenger');
  if p_ok then
    begin
      perform nx_push(array[r.driver_id], v_name || ' checked the car',
        v_name || ' tapped Correct Car.', 'car_check', 'booking', 'driver_ride', r.id::text, false, 'android');
    exception when others then null;
    end;
    perform log_activity('trip', 'Car Checked · Correct Car', 'booking', p_booking::text,
                         jsonb_build_object('ride_id', r.id), 'passenger');
    return jsonb_build_object('car_check', 'correct');
  end if;

  select trim(coalesce(v.color, '') || ' ' || coalesce(v.vehicle_model, '') || ' ' || coalesce(v.registration_number, ''))
  into v_car from vehicles v where v.id = r.vehicle_id;

  insert into reports (reporter_id, reported_user_id, ride_id, booking_id, category, details)
  values (auth.uid(), r.driver_id, r.id, p_booking, 'safety',
          'Not This Car: The Passenger said the car at the pickup is not the registered car ('
          || coalesce(nullif(v_car, ''), 'car') || '). The trip was blocked.');
  begin
    perform nx_push(array[r.driver_id], 'Trip Can''t Start',
      v_name || ' said this is not the registered car. NexRide Admin was alerted.',
      'car_check', 'booking', 'driver_ride', r.id::text, true, 'android');
  exception when others then null;
  end;
  perform log_activity('trip', 'Not This Car reported · trip blocked', 'booking', p_booking::text,
                       jsonb_build_object('ride_id', r.id), 'passenger');
  return jsonb_build_object('car_check', 'wrong');
end $$;
revoke all on function public.confirm_car(uuid, boolean) from public, anon;
grant execute on function public.confirm_car(uuid, boolean) to authenticated;


-- ===========================================================================
-- 4. Mark No-show: after Arrived AND 5 min after the Pickup Time.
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
  if now() < v_open then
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

revoke all on function public.mark_no_show(uuid) from public, anon;
grant execute on function public.mark_no_show(uuid) to authenticated;


-- ===========================================================================
-- 5. Driver late / Driver No-show (Passenger, 15 min after Pickup Time and
--    the Driver hasn't tapped Arrived).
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
  if v_dep is not null and now() > v_dep - interval '30 minutes' then
    raise exception using
      message = 'You can''t cancel within 30 minutes of pickup. Chat ' || v_driver || ' instead.',
      hint = 'nexride_user';
  end if;
  return new;
end $$;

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
  if now() < r.departure_time + interval '15 minutes' then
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
revoke all on function public.driver_late_action(uuid, text) from public, anon;
grant execute on function public.driver_late_action(uuid, text) to authenticated;


-- ===========================================================================
-- 6. Private chat: phone numbers and links are hidden; the original text is
--    kept for NexRide Admin only (reports). Chat closes 24 h after the trip.
-- ===========================================================================
alter table public.messages add column if not exists hidden_flag boolean not null default false;

create table if not exists public.message_originals (
  message_id text primary key,
  content    text not null,
  created_at timestamptz not null default now()
);
alter table public.message_originals enable row level security;
drop policy if exists "message originals: admins only" on public.message_originals;
create policy "message originals: admins only" on public.message_originals
  for select to authenticated using (nx_is_admin_user());

create or replace function public.nx_chat_filter(p_text text)
returns text
language plpgsql immutable
as $$
declare t text := coalesce(p_text, '');
begin
  -- Links: http(s)://…, www.…, wa.me/…, t.me/…, bit.ly/…
  t := regexp_replace(t, '(https?://\S+|www\.\S+|\m(wa\.me|t\.me|bit\.ly|tinyurl\.com)/\S*)', '[Link Hidden]', 'gi');
  -- Phone numbers: +60…, 01x-xxx xxxx, any run of 8+ digits (spaces / dashes allowed).
  t := regexp_replace(t, '(\+?6?0?1[0-9][\s.-]*[0-9]{3,4}[\s.-]*[0-9]{3,4})', '[Phone Number Hidden]', 'g');
  t := regexp_replace(t, '(\+?[0-9][0-9\s.-]{6,}[0-9])', '[Phone Number Hidden]', 'g');
  return t;
end $$;
grant execute on function public.nx_chat_filter(text) to authenticated;

create or replace function public._nx_messages_safe()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_done timestamptz;
  v_clean text;
begin
  -- Read-only 24 h after the trip ended.
  select r.completed_at into v_done
  from bookings b join rides r on r.id = b.ride_id
  where b.id = new.booking_id;
  if v_done is not null and now() > v_done + interval '24 hours' then
    raise exception using message = 'Chat closed. Chats close 24 hours after the trip.', hint = 'nexride_user';
  end if;

  v_clean := nx_chat_filter(new.content);
  if v_clean is distinct from new.content then
    new.hidden_flag := true;
    insert into message_originals (message_id, content) values (new.id::text, new.content)
    on conflict (message_id) do nothing;
    new.content := v_clean;
  end if;
  return new;
end $$;

drop trigger if exists nx_messages_safe on public.messages;
create trigger nx_messages_safe
  before insert on public.messages
  for each row execute function public._nx_messages_safe();

-- When does this chat close? (null = still open)
create or replace function public.chat_closes_at(p_booking uuid)
returns timestamptz
language sql stable security definer set search_path = public
as $$
  select r.completed_at + interval '24 hours'
  from bookings b join rides r on r.id = b.ride_id
  where b.id = p_booking
    and (b.passenger_id = auth.uid() or r.driver_id = auth.uid() or nx_is_admin_user())
$$;
revoke all on function public.chat_closes_at(uuid) from public, anon;
grant execute on function public.chat_closes_at(uuid) to authenticated;

notify pgrst, 'reload schema';
