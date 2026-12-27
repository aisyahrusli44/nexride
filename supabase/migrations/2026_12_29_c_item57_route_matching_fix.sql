-- ===========================================================================
-- Item 57 fix – Ride matching along the route ("Rides Passing By")
--
-- Bug: a Driver publishes KHAR → PT, a Passenger searches KHAR → ZUS and gets
-- nothing. The server matched only on rides.route_points, which the app filled
-- only after the "Places Around The Route" list finished loading. Rides
-- published before that had route_polyline saved but no route_points, so they
-- were skipped.
--
-- Fix:
--   1. nx_decode_polyline(): decodes the saved Google polyline in the database.
--   2. Trigger: every ride with a route_polyline also gets route_points
--      (all existing rides are repaired once below).
--   3. search_rides_along reads route_points, or decodes route_polyline.
--      Distance is to each road SEGMENT (not only the corners), the pickup must
--      come BEFORE the drop-off, both within 500 m. No Google call.
--   4. TEMPORARY: search_rides_along_debug() lists every ride it checked with
--      the distances, segment index and match true/false (the app prints it).
--      Drop it when you are done testing (one line at the bottom).
--
-- Run after 2026_12_29_a and 2026_12_29_b. Safe to run again.
-- ===========================================================================

-- 1. Google encoded polyline → jsonb [[lat,lng], …] -------------------------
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

-- Same as nx_route_hit, plus the index of the closest road segment.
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

-- 2. Every ride with a polyline also gets route_points ---------------------
create or replace function public._nx_rides_route_points()
returns trigger
language plpgsql
as $$
begin
  if new.route_polyline is not null
     and (new.route_points is null or coalesce(jsonb_array_length(new.route_points), 0) < 2) then
    begin
      new.route_points := public.nx_decode_polyline(new.route_polyline);
    exception when others then
      null;   -- a bad polyline never blocks publishing
    end;
  end if;
  return new;
end $$;

drop trigger if exists nx_rides_route_points on public.rides;
create trigger nx_rides_route_points
  before insert or update of route_polyline, route_points on public.rides
  for each row execute function public._nx_rides_route_points();

-- One-time repair of rides already published without route_points.
update public.rides
set route_points = public.nx_decode_polyline(route_polyline)
where route_polyline is not null
  and (route_points is null or coalesce(jsonb_array_length(route_points), 0) < 2);

-- 3. Passenger search: rides passing my pickup AND drop-off, in order -------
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
  v_s numeric;
  v_e numeric;
begin
  select * into a from nx_place(p_pickup);
  select * into b from nx_place(p_dropoff);
  if a.id is null or b.id is null or a.lat is null or b.lat is null then
    return;
  end if;
  for r in
    select rd.* from rides rd
    where coalesce(rd.accept_along_route, true)
      and (rd.route_points is not null or rd.route_polyline is not null)
      and coalesce(rd.status::text, '') = 'available'
      and coalesce(rd.trip_status, 'scheduled') = 'scheduled'
      and coalesce(rd.available_seats, 0) > 0
      and rd.departure_time > now() + interval '10 minutes'
      and rd.driver_id <> auth.uid()
      and not (rd.pickup_location_id::text = p_pickup and rd.destination_location_id::text = p_dropoff)
  loop
    if nx_gender_block(r.id, auth.uid()) is not null then continue; end if;
    v_pts := coalesce(r.route_points, nx_decode_polyline(r.route_polyline));
    select * into ha from nx_route_hit(v_pts, a.lat, a.lng);
    select * into hb from nx_route_hit(v_pts, b.lat, b.lng);
    if ha.off_m is null or hb.off_m is null or ha.off_m > 500 or hb.off_m > 500
       or hb.along_m <= ha.along_m then
      continue;
    end if;
    v_s := nx_route_km(r.id, ha.along_m);
    v_e := nx_route_km(r.id, hb.along_m);
    v_km := round(((hb.along_m - ha.along_m) / 1000)::numeric, 2);
    ride_id := r.id;
    driver_id := r.driver_id;
    driver_name := (select full_name from profiles where id = r.driver_id);
    pickup_location := r.pickup_location;
    destination := r.destination;
    departure_time := r.departure_time;
    available_seats := r.available_seats;
    passengers := nx_ride_pax(r.id);
    own_km := v_km;
    join_fare := coalesce(nx_seg_quote(r.id, v_s, v_e),
                          nx_share(nx_trip_fare(v_km), nx_ride_pax(r.id) + 1));
    pickup_off_m := round(ha.off_m)::int;
    dropoff_off_m := round(hb.off_m)::int;
    join_at := r.departure_time + make_interval(secs => ha.along_m / 8.33);   -- 30 km/h
    women_only := coalesce(r.women_only, false);
    return next;
  end loop;
end $$;
revoke all on function public.search_rides_along(text, text) from public, anon;
grant execute on function public.search_rides_along(text, text) to authenticated;

-- 4. TEMPORARY debug: every upcoming ride checked, with the numbers ---------
create or replace function public.search_rides_along_debug(p_pickup text, p_dropoff text)
returns table (
  ride_id        uuid,
  route          text,
  departure_time timestamptz,
  route_points   integer,
  pickup_off_m   integer,
  dropoff_off_m  integer,
  pickup_idx     integer,
  dropoff_idx    integer,
  pickup_along_m integer,
  dropoff_along_m integer,
  is_match       boolean,
  reason         text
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
  v_why text;
begin
  select * into a from nx_place(p_pickup);
  select * into b from nx_place(p_dropoff);
  if a.id is null or b.id is null or a.lat is null or b.lat is null then
    ride_id := null; route := coalesce(a.name, '?') || ' → ' || coalesce(b.name, '?');
    is_match := false;
    reason := 'Pickup or destination has no lat/lng in campus_locations';
    return next;
    return;
  end if;
  for r in
    select rd.* from rides rd
    where rd.departure_time > now() - interval '1 hour'
      and rd.driver_id <> auth.uid()
    order by rd.departure_time
    limit 40
  loop
    v_pts := coalesce(r.route_points, nx_decode_polyline(r.route_polyline));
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
      when nx_gender_block(r.id, auth.uid()) is not null then 'Gender Safety Rule'
      when ha.off_m > 500 then 'Pickup more than 500 m from the route'
      when hb.off_m > 500 then 'Drop-off more than 500 m from the route'
      when hb.along_m <= ha.along_m then 'Drop-off comes before pickup (opposite direction)'
      else 'Match'
    end;
    ride_id := r.id;
    route := coalesce(r.pickup_location, '?') || ' → ' || coalesce(r.destination, '?');
    departure_time := r.departure_time;
    route_points := coalesce(jsonb_array_length(v_pts), 0);
    pickup_off_m := round(ha.off_m)::int;
    dropoff_off_m := round(hb.off_m)::int;
    pickup_idx := ha.seg_idx;
    dropoff_idx := hb.seg_idx;
    pickup_along_m := round(ha.along_m)::int;
    dropoff_along_m := round(hb.along_m)::int;
    is_match := v_why = 'Match';
    reason := v_why;
    return next;
  end loop;
end $$;
revoke all on function public.search_rides_along_debug(text, text) from public, anon;
grant execute on function public.search_rides_along_debug(text, text) to authenticated;

notify pgrst, 'reload schema';

-- When testing is done, remove the debug function:
--   drop function if exists public.search_rides_along_debug(text, text); notify pgrst, 'reload schema';
