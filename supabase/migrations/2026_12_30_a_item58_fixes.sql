-- ===========================================================================
-- Item 58 – Fixes: ride matching server check, Join Request seats + status,
-- Matric No. from email, one account = one seat, ride requests.
--
-- Run AFTER 2026_12_29_a and 2026_12_29_b. File 2026_12_29_c is not needed
-- any more (everything it did is repeated here). Safe to run again.
--
-- 1. Rides Passing By – the server used ONLY rides.route_points. Rides that
--    have only route_polyline saved (or route_points saved as text) were
--    skipped, so "SERVER CONFIRMED: 0" and Request to Join was refused
--    ("This Driver is not taking Join Requests"). Now every check reads
--    nx_ride_points(): route_points, or the decoded Google polyline.
--    Same rules as the app: Pickup and Drop within 500 m of a road segment,
--    Pickup before Drop, leaves more than 10 min from now, ride open with a
--    free seat, Gender Safety Rules.
-- 2. Matric No. – see 2026_12_30_b_item59_siswa_matric.sql.
-- 3. Seats – a ride with 0 free seats is always 'full', and goes back to
--    'available' when a seat frees up (accept, cancel, Edit Ride, any update),
--    in the SAME update. Fixes "A ride with no available seats must have full
--    status." when the Driver accepts a Join Request.
-- 4. One account = one seat – every booking, Join Request and ride request
--    is 1 seat; the same account can't request the same ride twice.
-- 5. Ride requests – one active request per route per day; Smart Demand
--    counts open AND matched requests (a request still counts after a ride
--    is offered for it). Searches are never counted.
-- ===========================================================================


-- ---------------------------------------------------------------------------
-- 1a. Google encoded polyline → jsonb [[lat,lng], …]
-- ---------------------------------------------------------------------------
create or replace function public.nx_decode_polyline(p_line text)
returns jsonb
language plpgsql immutable
as $$
declare
  n      int := coalesce(length(p_line), 0);
  i      int := 1;
  k      int;
  b      int;
  shift  int;
  res    bigint;
  d      bigint;
  lat    bigint := 0;
  lng    bigint := 0;
  pts    text[] := '{}';
begin
  if n = 0 then return null; end if;
  while i <= n loop
    for k in 0 .. 1 loop
      shift := 0; res := 0;
      loop
        exit when i > n;
        b := ascii(substr(p_line, i, 1)) - 63;
        i := i + 1;
        res := res | ((b & 31)::bigint << shift);
        shift := shift + 5;
        exit when b < 32;
      end loop;
      d := case when (res & 1) = 1 then ~(res >> 1) else (res >> 1) end;
      if k = 0 then lat := lat + d; else lng := lng + d; end if;
    end loop;
    pts := pts || format('[%s,%s]', (lat::numeric / 100000)::text, (lng::numeric / 100000)::text);
  end loop;
  if coalesce(array_length(pts, 1), 0) < 2 then return null; end if;
  return ('[' || array_to_string(pts, ',') || ']')::jsonb;
end $$;
grant execute on function public.nx_decode_polyline(text) to authenticated;

-- route_points as a clean jsonb array (also when it was saved as text).
create or replace function public.nx_points_clean(p jsonb)
returns jsonb
language plpgsql immutable
as $$
declare v jsonb;
begin
  if p is null then return null; end if;
  v := p;
  if jsonb_typeof(v) = 'string' then
    begin
      v := (v #>> '{}')::jsonb;
    exception when others then
      return null;
    end;
  end if;
  if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) < 2 then
    return null;
  end if;
  return v;
end $$;

-- One ride's route: route_points, else the decoded route_polyline.
create or replace function public.nx_ride_points(p_ride uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  v_pts  jsonb;
  v_line text;
  v_out  jsonb;
begin
  select route_points, route_polyline into v_pts, v_line from rides where id = p_ride;
  v_out := nx_points_clean(v_pts);
  if v_out is null and coalesce(v_line, '') <> '' then
    begin
      v_out := nx_decode_polyline(v_line);
    exception when others then
      v_out := null;
    end;
  end if;
  return v_out;
end $$;
revoke all on function public.nx_ride_points(uuid) from public, anon, authenticated;

-- Closest road segment (index, metres from it, metres along the route).
create or replace function public.nx_route_hit_idx(p_points jsonb, p_lat double precision, p_lng double precision,
                                                   out off_m double precision, out along_m double precision,
                                                   out seg_idx int)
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
  off_m := null; along_m := null; seg_idx := null;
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
      off_m := d; along_m := acc + t * sqrt(len2); seg_idx := i;
    end if;
    acc := acc + sqrt(len2);
  end loop;
end $$;
grant execute on function public.nx_route_hit_idx(jsonb, double precision, double precision) to authenticated;

-- Every ride keeps a clean route_points (from the polyline when needed), so
-- the fare-by-segment helpers (nx_route_km, nx_seg_quote) work too.
create or replace function public._nx_rides_route_points()
returns trigger
language plpgsql
as $$
declare v jsonb;
begin
  v := public.nx_points_clean(new.route_points);
  if v is null and coalesce(new.route_polyline, '') <> '' then
    begin
      v := public.nx_decode_polyline(new.route_polyline);
    exception when others then
      v := null;   -- a bad polyline never blocks publishing
    end;
  end if;
  if v is not null then
    new.route_points := v;
  end if;
  return new;
end $$;

drop trigger if exists nx_rides_route_points on public.rides;
create trigger nx_rides_route_points
  before insert or update of route_polyline, route_points on public.rides
  for each row execute function public._nx_rides_route_points();


-- ---------------------------------------------------------------------------
-- 3. Seats ↔ status, always in the same update (runs before other triggers)
-- ---------------------------------------------------------------------------
create or replace function public._nx_rides_seat_status()
returns trigger
language plpgsql
as $$
begin
  if tg_op = 'INSERT' and coalesce(new.available_seats, 0) <= 0 then
    new.available_seats := greatest(1, least(6, coalesce(new.seats_offered, 1)));
  end if;
  if new.available_seats is not null and new.available_seats < 0 then
    new.available_seats := 0;
  end if;
  if coalesce(new.status::text, '') in ('available', 'full') then
    if coalesce(new.available_seats, 0) <= 0 then
      new.status := 'full';
    else
      new.status := 'available';
    end if;
  end if;
  return new;
end $$;

drop trigger if exists "00_nx_rides_seat_status" on public.rides;
create trigger "00_nx_rides_seat_status"
  before insert or update on public.rides
  for each row execute function public._nx_rides_seat_status();

-- One-time repair: rides already published (route points + seat status).
-- (The update fires both triggers above.)
update public.rides
set route_points = route_points
where (route_polyline is not null and nx_points_clean(route_points) is null)
   or (coalesce(status::text, '') = 'available' and coalesce(available_seats, 0) <= 0)
   or (coalesce(status::text, '') = 'full' and coalesce(available_seats, 0) > 0);


-- ---------------------------------------------------------------------------
-- 1b. Passenger search: rides passing my Pickup AND Drop, in order
-- ---------------------------------------------------------------------------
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
      and rd.departure_time > now() + interval '10 minutes'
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
revoke all on function public.search_rides_along(text, text) from public, anon;
grant execute on function public.search_rides_along(text, text) to authenticated;

-- TEMPORARY: why a ride did / didn't match (the app prints it only when the
-- phone and the server disagree). Drop it after testing (line at the bottom).
drop function if exists public.search_rides_along_debug(text, text);
create function public.search_rides_along_debug(p_pickup text, p_dropoff text)
returns table (
  ride_id         uuid,
  route           text,
  route_points    integer,
  pickup_off_m    integer,
  dropoff_off_m   integer,
  pickup_idx      integer,
  dropoff_idx     integer,
  is_match        boolean,
  reason          text
)
language plpgsql stable security definer set search_path = public
as $$
declare
  a record; b record; r record; ha record; hb record;
  v_pts jsonb; v_why text;
begin
  select * into a from nx_place(p_pickup);
  select * into b from nx_place(p_dropoff);
  if a.id is null or b.id is null or a.lat is null or b.lat is null then
    route := coalesce(a.name, '?') || ' → ' || coalesce(b.name, '?');
    is_match := false;
    reason := 'Pickup or destination has no lat/lng in campus_locations';
    return next;
    return;
  end if;
  for r in
    select rd.* from rides rd
    where rd.departure_time > now() - interval '1 hour' and rd.driver_id <> auth.uid()
    order by rd.departure_time limit 40
  loop
    v_pts := nx_ride_points(r.id);
    select * into ha from nx_route_hit_idx(v_pts, a.lat, a.lng);
    select * into hb from nx_route_hit_idx(v_pts, b.lat, b.lng);
    v_why := case
      when v_pts is null then 'No route saved for this ride'
      when r.pickup_location_id::text = p_pickup and r.destination_location_id::text = p_dropoff
        then 'Exact match (shown in the normal list)'
      when not coalesce(r.accept_along_route, true) then 'Driver turned off Accept Requests Along the Route'
      when coalesce(r.status::text, '') <> 'available' then 'Ride status is ' || coalesce(r.status::text, 'null')
      when coalesce(r.trip_status, 'scheduled') <> 'scheduled' then 'Trip status is ' || r.trip_status
      when coalesce(r.available_seats, 0) <= 0 then 'No free seats'
      when r.departure_time <= now() + interval '10 minutes' then 'Leaves in less than 10 min'
      when nx_gender_block(r.id, auth.uid()) is not null then 'Gender Safety Rule: ' || nx_gender_block(r.id, auth.uid())
      when ha.off_m > 500 then 'Pickup more than 500 m from the route'
      when hb.off_m > 500 then 'Drop-off more than 500 m from the route'
      when hb.along_m <= ha.along_m then 'Drop-off comes before pickup (opposite direction)'
      else 'Match'
    end;
    ride_id := r.id;
    route := coalesce(r.pickup_location, '?') || ' → ' || coalesce(r.destination, '?');
    route_points := coalesce(jsonb_array_length(v_pts), 0);
    pickup_off_m := round(ha.off_m)::int;
    dropoff_off_m := round(hb.off_m)::int;
    pickup_idx := ha.seg_idx;
    dropoff_idx := hb.seg_idx;
    is_match := v_why = 'Match';
    reason := v_why;
    return next;
  end loop;
end $$;
revoke all on function public.search_rides_along_debug(text, text) from public, anon;
grant execute on function public.search_rides_along_debug(text, text) to authenticated;


-- ---------------------------------------------------------------------------
-- 1c + 4. Request to Join: same route check as the search; 1 seat; no repeats
-- ---------------------------------------------------------------------------
create or replace function public.send_join_request(p_ride uuid, p_pickup text, p_dropoff text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  r   rides%rowtype;
  a   record; b record; ha record; hb record;
  v_pts jsonb;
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
  if r.driver_id = auth.uid() then
    raise exception using message = 'This is your own ride.', hint = 'nexride_user';
  end if;
  if coalesce(r.available_seats, 0) <= 0 then
    raise exception using message = 'This Ride Is Full', hint = 'nexride_user';
  end if;

  -- One account = one seat: never twice for the same ride.
  if exists (select 1 from join_requests where ride_id = p_ride and passenger_id = auth.uid()
             and (status = 'accepted' or (status = 'pending' and expires_at > now()))) then
    raise exception using message = 'You already requested this ride.', hint = 'nexride_user';
  end if;

  v_pts := nx_ride_points(p_ride);
  if not coalesce(r.accept_along_route, true) or v_pts is null then
    raise exception using message = 'This Driver is not taking Join Requests for this ride.', hint = 'nexride_user';
  end if;

  v_msg := nx_join_check(p_ride, auth.uid());
  if v_msg is not null then
    if v_msg = 'You are already on this ride.' then
      v_msg := 'You already requested this ride.';
    end if;
    raise exception using message = v_msg, hint = 'nexride_user';
  end if;

  select * into a from nx_place(p_pickup);
  select * into b from nx_place(p_dropoff);
  select * into ha from nx_route_hit_idx(v_pts, a.lat, a.lng);
  select * into hb from nx_route_hit_idx(v_pts, b.lat, b.lng);
  if ha.off_m is null or hb.off_m is null or ha.off_m > 500 or hb.off_m > 500 or hb.along_m <= ha.along_m then
    raise exception using message = 'Your pickup and drop-off are not on this ride''s route.', hint = 'nexride_user';
  end if;

  v_km := round(((hb.along_m - ha.along_m) / 1000)::numeric, 2);
  v_fare := null;
  begin
    v_fare := nx_seg_quote(p_ride, nx_route_km(p_ride, ha.along_m), nx_route_km(p_ride, hb.along_m));
  exception when others then
    v_fare := null;
  end;
  v_fare := coalesce(v_fare,
                     nx_share(least(nx_trip_fare(v_km), coalesce(r.trip_fare, nx_trip_fare(r.distance_km))),
                              nx_ride_pax(p_ride) + 1));

  insert into join_requests (ride_id, passenger_id, driver_id, pickup_id, dropoff_id, pickup_name, dropoff_name,
                             own_km, pickup_along_m, dropoff_along_m, pickup_off_m, dropoff_off_m, fare_shown)
  values (p_ride, auth.uid(), r.driver_id, a.id, b.id, a.name, b.name,
          v_km, ha.along_m, hb.along_m, ha.off_m, hb.off_m, v_fare)
  returning id, fare_shown into v_id, v_fare;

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


-- ---------------------------------------------------------------------------
-- 3b. Driver accepts a Join Request: seat and status in ONE update
-- ---------------------------------------------------------------------------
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
  v_fare numeric;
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
  if coalesce(r.available_seats, 0) <= 0 then
    raise exception using message = 'This Ride Is Full', hint = 'nexride_user';
  end if;
  v_msg := nx_join_check(q.ride_id, q.passenger_id);
  if v_msg is not null then
    raise exception using message = v_msg, hint = 'nexride_user';
  end if;

  v_pax  := nx_ride_pax(r.id) + 1;
  v_fare := least(coalesce(q.fare_shown, 999999),
                  nx_share(least(nx_trip_fare(q.own_km), coalesce(r.trip_fare, nx_trip_fare(r.distance_km))), v_pax));

  insert into bookings (ride_id, passenger_id, status, own_km, fare_locked)
  values (r.id, q.passenger_id, 'accepted', q.own_km, v_fare)
  returning id into v_book;
  -- One seat. The 00_nx_rides_seat_status trigger sets 'full' in this same
  -- update when it reaches 0.
  update rides set available_seats = greatest(coalesce(available_seats, 0) - 1, 0) where id = r.id;
  update join_requests set status = 'accepted', decided_at = now(), booking_id = v_book where id = p_id;
  update join_requests set status = 'cancelled', decided_at = now()
  where passenger_id = q.passenger_id and status = 'pending' and id <> p_id;

  perform nx_ride_reshare(r.id);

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


-- 2. Matric No. → moved to 2026_12_30_b_item59_siswa_matric.sql (no format check).


-- ---------------------------------------------------------------------------
-- 4 + 5. Ride requests: 1 seat, one active request per route per day
-- ---------------------------------------------------------------------------
create or replace function public._nx_ride_requests_one()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  new.passenger_count := 1;   -- one account = one seat
  if exists (
    select 1 from ride_requests q
    where q.passenger_id = new.passenger_id
      and q.pickup_location_id = new.pickup_location_id
      and q.destination_location_id = new.destination_location_id
      and q.travel_date = new.travel_date
      and q.status::text in ('open', 'matched')
  ) then
    raise exception using message = 'You already have a Ride Request for this route on this day.', hint = 'nexride_user';
  end if;
  return new;
end $$;

drop trigger if exists nx_ride_requests_one on public.ride_requests;
create trigger nx_ride_requests_one
  before insert on public.ride_requests
  for each row execute function public._nx_ride_requests_one();

-- Smart Demand: submitted requests only (open, or matched to a ride later).
create or replace function public.demand_requests_today()
returns table (
  location_id    text,
  place          text,
  location_code  text,
  campus         text,
  destination_id text,
  destination    text,
  slot           integer,
  requests       integer
)
language sql
stable
security definer
set search_path = public
as $$
  with rq as (
    select
      r.pickup_location_id,
      r.destination_location_id,
      extract(hour from r.departure_time)::int as h
    from ride_requests r
    where r.status::text in ('open', 'matched')
      and r.travel_date = (now() at time zone 'Asia/Kuala_Lumpur')::date
  )
  select
    p.id::text,
    p.location_name::text,
    p.location_code::text,
    p.campus::text,
    d.id::text,
    d.location_name::text,
    case when rq.h % 2 = 1 then rq.h else greatest(rq.h - 1, 1) end,
    count(*)::int
  from rq
  join campus_locations p on p.id = rq.pickup_location_id
  left join campus_locations d on d.id = rq.destination_location_id
  group by 1, 2, 3, 4, 5, 6, 7
  order by 8 desc, 7;
$$;
revoke all on function public.demand_requests_today() from public, anon;
grant execute on function public.demand_requests_today() to authenticated;

notify pgrst, 'reload schema';

-- After testing, remove the debug function:
--   drop function if exists public.search_rides_along_debug(text, text); notify pgrst, 'reload schema';
