-- ===========================================================================
-- Item 54 · File A · Fare v2 (win-win), Places Along the Route, Join Requests,
-- Gender Safety Rules.  Run AFTER every 2026_12_24_* file.  Safe to run again.
--
-- New columns:  rides.accept_along_route, rides.route_points,
--               bookings.own_km, bookings.gender_wait
-- New table:    join_requests
-- ===========================================================================


-- ===========================================================================
-- 0. Activity Log: new type 'safety' (Not This Car, Gender Safety Rule cancels).
-- ===========================================================================
alter table public.activity_log drop constraint if exists activity_log_type_check;
alter table public.activity_log add constraint activity_log_type_check
  check (type in ('trip', 'wallet', 'driver', 'settings', 'place',
                  'account', 'sos', 'payment', 'safety'));


-- ===========================================================================
-- 1. Fare v2
--    Trip Fare  = round(KM) × Fare per KM            (5.4 → 5, 5.5 → 6)
--    Each Pays  = min(Own Trip Fare,
--                     ceil_to_RM0.50((Own Trip Fare + Fare per KM × (n − 1)) / n))
--    No Surge Pricing: nothing depends on time, rain or demand.
-- ===========================================================================
create or replace function public.nx_fare_rate()
returns numeric
language sql stable security definer set search_path = public
as $$ select coalesce((select fare_per_km from app_settings limit 1), 1.00) $$;

create or replace function public.nx_trip_fare(p_km numeric)
returns numeric
language sql stable security definer set search_path = public
as $$ select round(greatest(round(coalesce(p_km, 0)), 1) * nx_fare_rate(), 2) $$;

-- Share for one Passenger whose own trip fare is p_own, in a ride with p_n Passengers.
create or replace function public.nx_share(p_own numeric, p_n integer)
returns numeric
language sql stable security definer set search_path = public
as $$
  select least(
    coalesce(p_own, 0),
    ceil(((coalesce(p_own, 0) + nx_fare_rate() * (greatest(coalesce(p_n, 1), 1) - 1))
          / greatest(coalesce(p_n, 1), 1)) * 2) / 2
  )::numeric(10,2)
$$;

revoke all on function public.nx_fare_rate() from public, anon;
revoke all on function public.nx_trip_fare(numeric) from public, anon;
revoke all on function public.nx_share(numeric, integer) from public, anon;
grant execute on function public.nx_fare_rate() to authenticated;
grant execute on function public.nx_trip_fare(numeric) to authenticated;
grant execute on function public.nx_share(numeric, integer) to authenticated;

-- Same signature and columns as before, new formula (full-route Passengers).
create or replace function public.calc_fare(p_distance_km numeric, p_passengers integer)
returns table (
  km_rounded      integer,
  trip_fare       numeric,
  each_pays       numeric,
  driver_collects numeric,
  commission      numeric,
  driver_earns    numeric
)
language plpgsql stable security definer set search_path = public
as $$
declare
  v_comm numeric := coalesce((select commission_rate from app_settings limit 1), 10);
  v_n    integer := greatest(coalesce(p_passengers, 1), 1);
begin
  km_rounded      := greatest(round(coalesce(p_distance_km, 0))::integer, 1);
  trip_fare       := nx_trip_fare(p_distance_km);
  each_pays       := nx_share(trip_fare, v_n);
  driver_collects := each_pays * v_n;
  commission      := round(driver_collects * v_comm / 100, 2);
  driver_earns    := driver_collects - commission;
  return next;
end $$;

revoke all on function public.calc_fare(numeric, integer) from public, anon;
grant execute on function public.calc_fare(numeric, integer) to authenticated;

-- Part-route Passengers (Join Requests) keep their own KM.
alter table public.bookings add column if not exists own_km numeric(8,2);

-- Own Trip Fare of one booking.
create or replace function public.nx_booking_own_fare(p_booking uuid)
returns numeric
language sql stable security definer set search_path = public
as $$
  select case when b.own_km is null then coalesce(r.trip_fare, nx_trip_fare(r.distance_km))
              else least(nx_trip_fare(b.own_km), coalesce(r.trip_fare, nx_trip_fare(r.distance_km))) end
  from bookings b join rides r on r.id = b.ride_id
  where b.id = p_booking
$$;
revoke all on function public.nx_booking_own_fare(uuid) from public, anon, authenticated;

-- Recalculate every share when Passengers join or leave. A share is never more
-- than the share shown when that Passenger booked (fare_locked only goes down).
create or replace function public.nx_ride_reshare(p_ride uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_km  numeric;
  v_pax integer;
  b     record;
  v_new numeric;
begin
  select distance_km into v_km from rides where id = p_ride;
  if v_km is null then
    return;
  end if;
  v_pax := nx_ride_pax(p_ride);

  -- rides.fare = share for the next full-route passenger (trigger recalculates).
  update rides set trip_fare = trip_fare where id = p_ride;

  if v_pax > 0 then
    for b in
      select id, fare_locked from bookings
      where ride_id = p_ride and status::text in ('accepted', 'completed')
    loop
      v_new := nx_share(nx_booking_own_fare(b.id), v_pax);
      if b.fare_locked is null or b.fare_locked > v_new then
        update bookings set fare_locked = v_new where id = b.id;
      end if;
    end loop;
  end if;
end $$;

revoke all on function public.nx_ride_reshare(uuid) from public, anon, authenticated;

-- One-time: open rides get the new shares (only ever lower).
do $$
declare v_ride record;
begin
  for v_ride in
    select id from rides
    where distance_km is not null and coalesce(status::text, '') in ('available', 'full')
  loop
    perform nx_ride_reshare(v_ride.id);
  end loop;
end $$;


-- ===========================================================================
-- 2. Places Along the Route
-- ===========================================================================
alter table public.rides add column if not exists accept_along_route boolean not null default true;
-- Route as [[lat, lng], …] about every 80 m (from Google Maps, saved by the app).
alter table public.rides add column if not exists route_points jsonb;

-- Distance (m) from a point to the route line, and how far along the route.
create or replace function public.nx_route_hit(p_points jsonb, p_lat double precision, p_lng double precision,
                                               out off_m double precision, out along_m double precision)
language plpgsql immutable
as $$
declare
  n   int := coalesce(jsonb_array_length(p_points), 0);
  kx  double precision := 111320 * cos(radians(p_lat));
  ky  double precision := 110540;
  i   int;
  p_ax double precision; p_ay double precision; p_bx double precision; p_by double precision;
  dx double precision; dy double precision; len2 double precision; t double precision;
  cx double precision; cy double precision; d double precision; acc double precision := 0;
begin
  off_m := null; along_m := null;
  if n < 2 or p_lat is null or p_lng is null then return; end if;
  for i in 0 .. n - 2 loop
    p_ax := ((p_points->i->>1)::double precision - p_lng) * kx;
    p_ay := ((p_points->i->>0)::double precision - p_lat) * ky;
    p_bx := ((p_points->(i+1)->>1)::double precision - p_lng) * kx;
    p_by := ((p_points->(i+1)->>0)::double precision - p_lat) * ky;
    dx := p_bx - p_ax; dy := p_by - p_ay; len2 := dx*dx + dy*dy;
    t := case when len2 = 0 then 0 else greatest(0, least(1, -(p_ax*dx + p_ay*dy) / len2)) end;
    cx := p_ax + t*dx; cy := p_ay + t*dy;
    d := sqrt(cx*cx + cy*cy);
    if off_m is null or d < off_m then
      off_m := d; along_m := acc + t * sqrt(len2);
    end if;
    acc := acc + sqrt(len2);
  end loop;
end $$;

grant execute on function public.nx_route_hit(jsonb, double precision, double precision) to authenticated;


-- ===========================================================================
-- 3. Gender Safety Rules
--    Female Driver → Female Passengers only.
--    Male Driver   → Male Passengers, or Female Passengers only when 2 or more
--                    Female Passengers are in the ride.
--    One man + one woman alone in a car is never allowed: a single Female
--    Passenger on a Male Driver's ride is "Waiting for 2nd Female Passenger".
-- ===========================================================================
alter table public.bookings add column if not exists gender_wait boolean not null default false;

create or replace function public.nx_gender_of(p_user uuid)
returns text
language sql stable security definer set search_path = public
as $$ select lower(btrim(coalesce((select gender::text from profiles where id = p_user), ''))) $$;
revoke all on function public.nx_gender_of(uuid) from public, anon, authenticated;

-- Returns the red message if this Passenger can't be on this ride, else null.
create or replace function public.nx_gender_block(p_ride uuid, p_passenger uuid)
returns text
language plpgsql stable security definer set search_path = public
as $$
declare
  v_driver uuid;
  v_women  boolean;
  dg text;
  pg text;
begin
  select driver_id, coalesce(women_only, false) into v_driver, v_women from rides where id = p_ride;
  if v_driver is null then return null; end if;
  pg := nx_gender_of(p_passenger);
  dg := nx_gender_of(v_driver);
  if pg = '' then
    return 'Please complete your profile (Gender) first.';
  end if;
  if (v_women or dg = 'female') and pg <> 'female' then
    return 'This ride is for Female passengers only.';
  end if;
  return null;
end $$;
revoke all on function public.nx_gender_block(uuid, uuid) from public, anon, authenticated;

-- Before a booking becomes pending / accepted.
create or replace function public._nx_bookings_gender_rule()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare v_msg text;
begin
  if new.status::text not in ('pending', 'accepted') then
    return new;
  end if;
  if tg_op = 'UPDATE' and old.status::text = new.status::text then
    return new;
  end if;
  v_msg := nx_gender_block(new.ride_id, new.passenger_id);
  if v_msg is not null then
    raise exception using message = v_msg, hint = 'nexride_user';
  end if;
  return new;
end $$;

drop trigger if exists nx_bookings_gender_rule on public.bookings;
create trigger nx_bookings_gender_rule
  before insert or update of status on public.bookings
  for each row execute function public._nx_bookings_gender_rule();

-- Keeps gender_wait right for every Female Passenger of a Male Driver's ride.
create or replace function public.nx_gender_sync(p_ride uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_driver uuid;
  v_f int;
begin
  select driver_id into v_driver from rides where id = p_ride;
  if v_driver is null then return; end if;
  if nx_gender_of(v_driver) = 'female' then
    update bookings set gender_wait = false where ride_id = p_ride and gender_wait;
    return;
  end if;
  select count(*) into v_f from bookings b
  where b.ride_id = p_ride and b.status::text = 'accepted' and nx_gender_of(b.passenger_id) = 'female';
  update bookings b set gender_wait = (v_f = 1)
  where b.ride_id = p_ride and b.status::text = 'accepted'
    and nx_gender_of(b.passenger_id) = 'female'
    and b.gender_wait is distinct from (v_f = 1);
  update bookings set gender_wait = false
  where ride_id = p_ride and status::text <> 'accepted' and gender_wait;
end $$;
revoke all on function public.nx_gender_sync(uuid) from public, anon, authenticated;

create or replace function public._nx_bookings_gender_sync()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  perform nx_gender_sync(coalesce(new.ride_id, old.ride_id));
  return null;
exception when others then
  raise warning 'nx_gender_sync: %', sqlerrm;
  return null;
end $$;

drop trigger if exists nx_bookings_gender_sync on public.bookings;
create trigger nx_bookings_gender_sync
  after insert or delete or update of status on public.bookings
  for each row execute function public._nx_bookings_gender_sync();

-- Ride Details: should the pink "Gender Safety Rule" box show for me?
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
    'booking_closes_at', r.departure_time - interval '10 minutes',
    'my_wait', exists (select 1 from bookings where ride_id = p_ride and passenger_id = auth.uid()
                       and status::text = 'accepted' and gender_wait)
  );
end $$;
revoke all on function public.ride_gender_info(uuid) from public, anon;
grant execute on function public.ride_gender_info(uuid) to authenticated;

-- Cron: a single waiting Female Passenger when booking closes → free cancel.
create or replace function public.nx_gender_tick()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  b record;
  v_n int := 0;
begin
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


-- ===========================================================================
-- 4. Join Requests along the route
-- ===========================================================================
create table if not exists public.join_requests (
  id              uuid primary key default gen_random_uuid(),
  ride_id         uuid not null references public.rides (id) on delete cascade,
  passenger_id    uuid not null references auth.users (id) on delete cascade,
  driver_id       uuid not null references auth.users (id) on delete cascade,
  pickup_id       text not null,
  dropoff_id      text not null,
  pickup_name     text,
  dropoff_name    text,
  own_km          numeric(8,2) not null,
  pickup_along_m  double precision,
  dropoff_along_m double precision,
  pickup_off_m    double precision,
  dropoff_off_m   double precision,
  fare_shown      numeric(10,2),
  status          text not null default 'pending'
                  check (status in ('pending', 'accepted', 'declined', 'expired', 'cancelled')),
  booking_id      uuid,
  created_at      timestamptz not null default now(),
  expires_at      timestamptz not null default now() + interval '10 minutes',
  decided_at      timestamptz
);
create index if not exists join_requests_driver_idx on public.join_requests (driver_id, status);
create index if not exists join_requests_passenger_idx on public.join_requests (passenger_id, status);

alter table public.join_requests enable row level security;
drop policy if exists "join requests: own or driver or admin" on public.join_requests;
create policy "join requests: own or driver or admin" on public.join_requests
  for select to authenticated
  using (passenger_id = auth.uid() or driver_id = auth.uid() or nx_is_admin_user());
-- Writes only through the functions below.

-- Place row (id as text, lat/lng, name).
create or replace function public.nx_place(p_id text)
returns table (id text, name text, lat double precision, lng double precision)
language sql stable security definer set search_path = public
as $$
  select c.id::text, c.location_name, c.latitude::double precision, c.longitude::double precision
  from campus_locations c where c.id::text = p_id
$$;
revoke all on function public.nx_place(text) from public, anon, authenticated;

-- Rides passing within 500 m of my pickup AND drop-off, in the right order.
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
  v_km numeric;
  v_pax int;
begin
  select * into a from nx_place(p_pickup);
  select * into b from nx_place(p_dropoff);
  if a.id is null or b.id is null or a.lat is null or b.lat is null then
    return;
  end if;
  for r in
    select rd.* from rides rd
    where coalesce(rd.accept_along_route, true)
      and rd.route_points is not null
      and coalesce(rd.status::text, '') = 'available'
      and coalesce(rd.trip_status, 'scheduled') = 'scheduled'
      and coalesce(rd.available_seats, 0) > 0
      and rd.departure_time > now() + interval '10 minutes'
      and rd.driver_id <> auth.uid()
      and not (rd.pickup_location_id::text = p_pickup and rd.destination_location_id::text = p_dropoff)
  loop
    if nx_gender_block(r.id, auth.uid()) is not null then continue; end if;
    select * into ha from nx_route_hit(r.route_points, a.lat, a.lng);
    select * into hb from nx_route_hit(r.route_points, b.lat, b.lng);
    if ha.off_m is null or hb.off_m is null or ha.off_m > 500 or hb.off_m > 500
       or hb.along_m <= ha.along_m then
      continue;
    end if;
    v_km  := round(((hb.along_m - ha.along_m) / 1000)::numeric, 2);
    v_pax := nx_ride_pax(r.id);
    ride_id := r.id;
    driver_id := r.driver_id;
    driver_name := (select full_name from profiles where id = r.driver_id);
    pickup_location := r.pickup_location;
    destination := r.destination;
    departure_time := r.departure_time;
    available_seats := r.available_seats;
    passengers := v_pax;
    own_km := v_km;
    join_fare := nx_share(least(nx_trip_fare(v_km), coalesce(r.trip_fare, nx_trip_fare(r.distance_km))), v_pax + 1);
    pickup_off_m := round(ha.off_m)::int;
    dropoff_off_m := round(hb.off_m)::int;
    -- 30 km/h average on campus roads.
    join_at := r.departure_time + make_interval(secs => ha.along_m / 8.33);
    women_only := coalesce(r.women_only, false);
    return next;
  end loop;
end $$;
revoke all on function public.search_rides_along(text, text) from public, anon;
grant execute on function public.search_rides_along(text, text) to authenticated;

-- Shared checks for sending and accepting. Returns the red message or null.
create or replace function public.nx_join_check(p_ride uuid, p_passenger uuid, p_ignore_req uuid default null)
returns text
language plpgsql stable security definer set search_path = public
as $$
declare
  r rides%rowtype;
  v_msg text;
  v_clash timestamptz;
begin
  select * into r from rides where id = p_ride;
  if not found or coalesce(r.status::text, '') not in ('available')
     or coalesce(r.trip_status, 'scheduled') <> 'scheduled' then
    return 'Sorry, this ride is no longer available.';
  end if;
  if coalesce(r.available_seats, 0) <= 0 then
    return 'Sorry, there is no free seat on this ride.';
  end if;
  v_msg := nx_gender_block(p_ride, p_passenger);
  if v_msg is not null then return v_msg; end if;
  if exists (select 1 from bookings where ride_id = p_ride and passenger_id = p_passenger
             and status::text in ('pending', 'accepted')) then
    return 'You are already on this ride.';
  end if;
  select r2.departure_time into v_clash
  from bookings bk join rides r2 on r2.id = bk.ride_id
  where bk.passenger_id = p_passenger
    and bk.status::text in ('pending', 'accepted')
    and r2.id <> p_ride
    and coalesce(r2.status::text, '') not in ('cancelled', 'expired', 'completed')
    and abs(extract(epoch from (r2.departure_time - r.departure_time))) < 3600
  limit 1;
  if v_clash is not null then
    return 'You already have a ride at '
           || ltrim(to_char(v_clash at time zone 'Asia/Kuala_Lumpur', 'HH12:MI AM'), '0')
           || '. Cancel it first.';
  end if;
  return null;
end $$;
revoke all on function public.nx_join_check(uuid, uuid, uuid) from public, anon, authenticated;

create or replace function public.send_join_request(p_ride uuid, p_pickup text, p_dropoff text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  r   rides%rowtype;
  a   record; b record; ha record; hb record;
  v_msg text;
  v_km numeric;
  v_fare numeric;
  v_id uuid;
  v_unpaid text;
  v_name text;
begin
  perform nx_require_not_blocked(auth.uid(), 'book rides');
  v_unpaid := nx_unpaid_driver_name(auth.uid());
  if v_unpaid is not null then
    raise exception using message = 'You have an unpaid fare. Pay ' || v_unpaid || ' first.', hint = 'nexride_user';
  end if;

  select * into r from rides where id = p_ride;
  if not found then
    raise exception using message = 'Sorry, this ride is no longer available.', hint = 'nexride_user';
  end if;
  if not coalesce(r.accept_along_route, true) or r.route_points is null then
    raise exception using message = 'This Driver is not taking Join Requests for this ride.', hint = 'nexride_user';
  end if;

  v_msg := nx_join_check(p_ride, auth.uid());
  if v_msg is not null then
    raise exception using message = v_msg, hint = 'nexride_user';
  end if;

  select * into a from nx_place(p_pickup);
  select * into b from nx_place(p_dropoff);
  select * into ha from nx_route_hit(r.route_points, a.lat, a.lng);
  select * into hb from nx_route_hit(r.route_points, b.lat, b.lng);
  if ha.off_m is null or hb.off_m is null or ha.off_m > 500 or hb.off_m > 500 or hb.along_m <= ha.along_m then
    raise exception using message = 'Your pickup and drop-off are not on this ride''s route.', hint = 'nexride_user';
  end if;

  if exists (select 1 from join_requests where ride_id = p_ride and passenger_id = auth.uid()
             and status = 'pending' and expires_at > now()) then
    raise exception using message = 'You already sent a Join Request for this ride.', hint = 'nexride_user';
  end if;

  v_km   := round(((hb.along_m - ha.along_m) / 1000)::numeric, 2);
  v_fare := nx_share(least(nx_trip_fare(v_km), coalesce(r.trip_fare, nx_trip_fare(r.distance_km))),
                     nx_ride_pax(p_ride) + 1);

  insert into join_requests (ride_id, passenger_id, driver_id, pickup_id, dropoff_id, pickup_name, dropoff_name,
                             own_km, pickup_along_m, dropoff_along_m, pickup_off_m, dropoff_off_m, fare_shown)
  values (p_ride, auth.uid(), r.driver_id, a.id, b.id, a.name, b.name,
          v_km, ha.along_m, hb.along_m, ha.off_m, hb.off_m, v_fare)
  returning id into v_id;

  v_name := coalesce(nx_first_name(auth.uid()), 'A Passenger');
  begin
    perform nx_notify(r.driver_id, 'New Join Request',
      v_name || ' wants to join your ride from ' || coalesce(a.name, 'a stop') || ' to ' || coalesce(b.name, 'a stop')
      || '. Reply within 10 min.', 'join_request', null);
    perform nx_push(array[r.driver_id], 'New Join Request',
      v_name || ' wants to join from ' || coalesce(a.name, 'a stop') || ' to ' || coalesce(b.name, 'a stop') || '. Reply within 10 min.',
      'join_request', 'booking', 'join_request', v_id::text, false, 'android');
  exception when others then
    raise warning 'join request push failed: %', sqlerrm;
  end;
  perform log_activity('trip', 'Sent Join Request · ' || coalesce(a.name, '') || ' → ' || coalesce(b.name, ''),
                       'join_request', v_id::text, jsonb_build_object('ride_id', p_ride), 'passenger');

  return jsonb_build_object('id', v_id, 'fare', v_fare, 'expires_at', now() + interval '10 minutes');
end $$;
revoke all on function public.send_join_request(uuid, text, text) from public, anon;
grant execute on function public.send_join_request(uuid, text, text) to authenticated;

-- Everything the Driver's "Join Request" screen shows (no phone numbers).
create or replace function public.join_request_detail(p_id uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  q   join_requests%rowtype;
  r   rides%rowtype;
  v_pax int;
  v_rate numeric := nx_fare_rate();
  v_trip numeric;
  v_now jsonb := '[]'::jsonb;
  v_coll_now numeric := 0;
  v_coll_new numeric := 0;
  bk record;
  v_share_now numeric; v_share_new numeric;
  v_extra_km numeric;
  v_check jsonb;
  v_msg text;
  v_seat boolean; v_gender text; v_clash text; v_route boolean;
  v_join_share numeric;
begin
  select * into q from join_requests where id = p_id;
  if not found or (q.driver_id <> auth.uid() and q.passenger_id <> auth.uid() and not nx_is_admin_user()) then
    raise exception using message = 'This Join Request could not be found.', hint = 'nexride_user';
  end if;
  if q.status = 'pending' and q.expires_at <= now() then
    update join_requests set status = 'expired', decided_at = now() where id = p_id;
    q.status := 'expired';
  end if;
  select * into r from rides where id = q.ride_id;
  v_pax  := nx_ride_pax(r.id);
  v_trip := coalesce(r.trip_fare, nx_trip_fare(r.distance_km));

  for bk in
    select b.id, b.passenger_id, b.fare_locked, p.full_name
    from bookings b left join profiles p on p.id = b.passenger_id
    where b.ride_id = r.id and b.status::text = 'accepted'
    order by b.created_at
  loop
    v_share_now := coalesce(bk.fare_locked, nx_share(nx_booking_own_fare(bk.id), v_pax));
    v_share_new := least(v_share_now, nx_share(nx_booking_own_fare(bk.id), v_pax + 1));
    v_coll_now := v_coll_now + v_share_now;
    v_coll_new := v_coll_new + v_share_new;
    v_now := v_now || jsonb_build_object('name', coalesce(bk.full_name, 'Passenger'),
                                         'now', v_share_now, 'if_accepted', v_share_new, 'is_new', false);
  end loop;
  v_join_share := least(coalesce(q.fare_shown, 999999), nx_share(least(nx_trip_fare(q.own_km), v_trip), v_pax + 1));
  v_coll_new := v_coll_new + v_join_share;
  v_now := v_now || jsonb_build_object('name', coalesce((select full_name from profiles where id = q.passenger_id), 'New Passenger'),
                                       'now', null, 'if_accepted', v_join_share, 'is_new', true);

  v_extra_km := round(((coalesce(q.pickup_off_m, 0) + coalesce(q.dropoff_off_m, 0)) * 2 / 1000)::numeric, 1);

  v_seat   := coalesce(r.available_seats, 0) > 0;
  v_gender := nx_gender_block(r.id, q.passenger_id);
  v_msg    := nx_join_check(r.id, q.passenger_id);
  v_clash  := case when v_msg like 'You already have a ride%' then v_msg end;
  v_route  := coalesce(q.pickup_off_m, 9999) <= 500 and coalesce(q.dropoff_off_m, 9999) <= 500;
  v_check := jsonb_build_object(
    'gender', v_gender is null, 'gender_text', coalesce(v_gender, 'Gender Safety Rule OK'),
    'route', v_route,
    'no_clash', v_clash is null,
    'seat', v_seat,
    'all_ok', v_msg is null and v_route
  );

  return jsonb_build_object(
    'id', q.id, 'status', q.status, 'expires_at', q.expires_at, 'created_at', q.created_at,
    'ride', jsonb_build_object(
      'id', r.id, 'pickup', r.pickup_location, 'destination', r.destination,
      'departure_time', r.departure_time, 'available_seats', r.available_seats,
      'passengers', v_pax, 'trip_fare', v_trip, 'distance_km', r.distance_km),
    'passenger', (
      select jsonb_build_object(
        'id', p.id, 'name', p.full_name, 'gender', initcap(coalesce(p.gender::text, '')),
        'avatar_url', p.avatar_url,
        'rating', (select round(avg(stars)::numeric, 1) from ratings where ratee_id = p.id),
        'rating_count', (select count(*) from ratings where ratee_id = p.id),
        'rides', (select count(*) from bookings where passenger_id = p.id and status::text = 'completed'),
        'verified', true)
      from profiles p where p.id = q.passenger_id),
    'stops', jsonb_build_array(
      jsonb_build_object('kind', 'pickup', 'name', r.pickup_location, 'at', r.departure_time),
      jsonb_build_object('kind', 'join', 'name', q.pickup_name,
        'at', r.departure_time + make_interval(secs => coalesce(q.pickup_along_m, 0) / 8.33)),
      jsonb_build_object('kind', 'leave', 'name', q.dropoff_name,
        'at', r.departure_time + make_interval(secs => coalesce(q.dropoff_along_m, 0) / 8.33 + 60)),
      jsonb_build_object('kind', 'destination', 'name', r.destination,
        'at', r.departure_time + make_interval(secs => coalesce(r.distance_km, 0) * 1000 / 8.33 + 120))),
    'extra_min', ceil(v_extra_km / 30 * 60 + 2),
    'extra_km', v_extra_km,
    'own_km', q.own_km,
    'fares', v_now,
    'collect_now', v_coll_now,
    'collect_new', v_coll_new,
    'checks', v_check
  );
end $$;
revoke all on function public.join_request_detail(uuid) from public, anon;
grant execute on function public.join_request_detail(uuid) to authenticated;

-- Driver: Accept / Decline. No reply in 10 min = Declined (no penalty).
create or replace function public.respond_join_request(p_id uuid, p_accept boolean)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  q   join_requests%rowtype;
  r   rides%rowtype;
  v_msg text;
  v_book uuid;
  v_pax int;
  v_driver text;
  bk record;
begin
  select * into q from join_requests where id = p_id for update;
  if not found or q.driver_id <> auth.uid() then
    raise exception using message = 'This Join Request could not be found.', hint = 'nexride_user';
  end if;
  if q.status <> 'pending' then
    return jsonb_build_object('status', q.status);
  end if;
  if q.expires_at <= now() then
    update join_requests set status = 'expired', decided_at = now() where id = p_id;
    raise exception using message = 'This Join Request expired after 10 minutes.', hint = 'nexride_user';
  end if;
  v_driver := coalesce(nx_first_name(q.driver_id), 'The Driver');

  if not p_accept then
    update join_requests set status = 'declined', decided_at = now() where id = p_id;
    begin
      perform nx_notify(q.passenger_id, 'Join Request Declined',
        v_driver || ' can''t take you on this ride. Tap to see other rides.', 'join_request', null);
      perform nx_push(array[q.passenger_id], 'Join Request Declined',
        v_driver || ' can''t take you on this ride. Tap to see other rides.',
        'join_declined', 'booking', 'find_ride', q.ride_id::text, false, 'android');
    exception when others then null;
    end;
    perform log_activity('trip', 'Declined Join Request', 'join_request', p_id::text,
                         jsonb_build_object('ride_id', q.ride_id), 'driver');
    return jsonb_build_object('status', 'declined');
  end if;

  select * into r from rides where id = q.ride_id for update;
  v_msg := nx_join_check(q.ride_id, q.passenger_id);
  if v_msg is not null then
    raise exception using message = v_msg, hint = 'nexride_user';
  end if;

  v_pax := nx_ride_pax(r.id) + 1;
  insert into bookings (ride_id, passenger_id, status, own_km, fare_locked)
  values (r.id, q.passenger_id, 'accepted', q.own_km,
          least(coalesce(q.fare_shown, 999999),
                nx_share(least(nx_trip_fare(q.own_km), coalesce(r.trip_fare, nx_trip_fare(r.distance_km))), v_pax)))
  returning id into v_book;
  update rides set available_seats = greatest(coalesce(available_seats, 0) - 1, 0) where id = r.id;
  update join_requests set status = 'accepted', decided_at = now(), booking_id = v_book where id = p_id;
  -- Other pending requests by this passenger for rides at the same time are no longer needed.
  update join_requests set status = 'cancelled', decided_at = now()
  where passenger_id = q.passenger_id and status = 'pending' and id <> p_id;

  perform nx_ride_reshare(r.id);

  -- Everyone hears their new (lower or same) fare.
  for bk in
    select b.id, b.passenger_id, b.fare_locked from bookings b
    where b.ride_id = r.id and b.status::text = 'accepted'
  loop
    begin
      if bk.id = v_book then
        perform nx_notify(bk.passenger_id, 'Join Request Accepted',
          v_driver || ' accepted. Your Fare is ' || nx_money(bk.fare_locked) || '. Meet at ' || coalesce(q.pickup_name, 'your pickup') || '.',
          'join_request', bk.id);
        perform nx_push(array[bk.passenger_id], 'Join Request Accepted',
          v_driver || ' accepted. Your Fare is ' || nx_money(bk.fare_locked) || '.',
          'booking_accepted', 'booking', 'booking', bk.id::text, false, 'android');
      else
        perform nx_notify(bk.passenger_id, 'New Passenger Joined',
          'A Passenger joined your ride. Your Fare is now ' || nx_money(bk.fare_locked) || '.', 'fare_update', bk.id);
        perform nx_push(array[bk.passenger_id], 'New Passenger Joined',
          'Your Fare is now ' || nx_money(bk.fare_locked) || '.',
          'fare_update', 'booking', 'booking', bk.id::text, false, 'android');
      end if;
    exception when others then null;
    end;
  end loop;

  perform log_activity('trip', 'Accepted Join Request · ' || coalesce(q.pickup_name, '') || ' → ' || coalesce(q.dropoff_name, ''),
                       'booking', v_book::text, jsonb_build_object('join_request', p_id), 'driver');
  return jsonb_build_object('status', 'accepted', 'booking_id', v_book);
end $$;
revoke all on function public.respond_join_request(uuid, boolean) from public, anon;
grant execute on function public.respond_join_request(uuid, boolean) to authenticated;

-- Passenger: my Join Requests (latest first).
create or replace function public.my_join_requests()
returns setof join_requests
language sql stable security definer set search_path = public
as $$
  select * from join_requests where passenger_id = auth.uid() order by created_at desc limit 20
$$;
revoke all on function public.my_join_requests() from public, anon;
grant execute on function public.my_join_requests() to authenticated;

-- Driver: my pending Join Requests.
create or replace function public.driver_join_requests()
returns table (id uuid, ride_id uuid, passenger_name text, pickup_name text, dropoff_name text,
               fare_shown numeric, expires_at timestamptz)
language sql stable security definer set search_path = public
as $$
  select q.id, q.ride_id, p.full_name, q.pickup_name, q.dropoff_name, q.fare_shown, q.expires_at
  from join_requests q left join profiles p on p.id = q.passenger_id
  where q.driver_id = auth.uid() and q.status = 'pending' and q.expires_at > now()
  order by q.created_at
$$;
revoke all on function public.driver_join_requests() from public, anon;
grant execute on function public.driver_join_requests() to authenticated;

-- Cron: no reply in 10 min = Declined.
create or replace function public.nx_join_tick()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare q record; v_n int := 0;
begin
  for q in
    update join_requests set status = 'expired', decided_at = now()
    where status = 'pending' and expires_at <= now()
    returning id, passenger_id, ride_id
  loop
    v_n := v_n + 1;
    begin
      perform nx_notify(q.passenger_id, 'Join Request Declined',
        'The Driver didn''t reply in 10 minutes. Tap to see other rides.', 'join_request', null);
      perform nx_push(array[q.passenger_id], 'Join Request Declined',
        'The Driver didn''t reply in 10 minutes. Tap to see other rides.',
        'join_declined', 'booking', 'find_ride', q.ride_id::text, false, 'android');
    exception when others then null;
    end;
  end loop;
  return jsonb_build_object('join_expired', v_n);
end $$;
revoke all on function public.nx_join_tick() from public, anon, authenticated;

notify pgrst, 'reload schema';
