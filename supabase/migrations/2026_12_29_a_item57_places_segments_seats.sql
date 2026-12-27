-- ===========================================================================
-- Item 57: Places Around The Route, ride matching along the route,
--          fare by route segment, flexible seats (1–6).
-- Run once in the Supabase SQL Editor, AFTER 2026_12_28_b_item56_route_engine.sql.
-- Safe to run again.
--
-- New columns:
--   campus_locations.is_hidden      (Admin "Hide": never shown again)
--   suggested_places.is_hidden      (hidden Google places, by google_place_id)
--   route_cache.places              (Places Around The Route cache, 30 days)
--   bookings.seg_start_km, seg_end_km  (where this Passenger gets on / off,
--                                       in KM along the ride; null = start / end)
--   bookings.fare_quoted            (the fare shown when the Passenger joined)
-- No new tables.
-- ===========================================================================


-- ===========================================================================
-- 1. Places Around The Route
-- ===========================================================================
alter table public.campus_locations add column if not exists is_hidden boolean not null default false;
alter table public.campus_locations add column if not exists created_by uuid;
alter table public.suggested_places add column if not exists is_hidden boolean not null default false;
alter table public.route_cache add column if not exists places jsonb;

-- A hidden place is never shown in the app: hiding also turns off "Show in App",
-- so every picker, search and list that already checks is_active skips it.
create or replace function public._nx_locations_hidden()
returns trigger
language plpgsql
as $$
begin
  if new.is_hidden then
    new.is_active := false;
  end if;
  return new;
end $$;
drop trigger if exists nx_locations_hidden on public.campus_locations;
create trigger nx_locations_hidden
  before insert or update on public.campus_locations
  for each row execute function public._nx_locations_hidden();

-- Any signed-in user: "Add New Place" (name + pin). Shown to everyone at once,
-- no approval step. Returns the place (an existing one if the same name is
-- already within 100 m).
create or replace function public.add_place(p_name text, p_lat double precision, p_lng double precision)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
  v_type text;
  v_area text;
  v_id   text;
  v_old  record;
begin
  if auth.uid() is null then
    raise exception using message = 'Please sign in first.', hint = 'nexride_user';
  end if;
  if v_name = '' then
    raise exception using message = 'Enter the Place Name.', hint = 'nexride_user';
  end if;
  if length(v_name) > 60 then
    raise exception using message = 'Place Name is too long (max 60 letters).', hint = 'nexride_user';
  end if;
  if p_lat is null or p_lng is null then
    raise exception using message = 'Pick the Location on the map.', hint = 'nexride_user';
  end if;
  -- Peninsular Malaysia only (stops a pin dropped in the sea or abroad).
  if p_lat not between 1.0 and 7.5 or p_lng not between 99.5 and 104.8 then
    raise exception using message = 'Pick a Location in Malaysia.', hint = 'nexride_user';
  end if;

  -- Same name close by (also hidden ones: a hidden place stays hidden).
  select c.id::text as id, c.location_name, c.is_hidden into v_old
  from campus_locations c
  where lower(c.location_name) = lower(v_name)
    and c.latitude is not null and c.longitude is not null
    and abs(c.latitude - p_lat) < 0.001 and abs(c.longitude - p_lng) < 0.001
  limit 1;
  if v_old.id is not null then
    if v_old.is_hidden then
      raise exception using message = 'This place was hidden by NexRide Admin.', hint = 'nexride_user';
    end if;
    return jsonb_build_object('id', v_old.id, 'name', v_old.location_name, 'existing', true);
  end if;

  -- Area of the nearest place within about 1.5 KM, else Town (OTHER).
  select upper(btrim(c.campus::text)) into v_area
  from campus_locations c
  where c.latitude is not null and c.longitude is not null
    and abs(c.latitude - p_lat) < 0.015 and abs(c.longitude - p_lng) < 0.015
  order by (c.latitude - p_lat) ^ 2 + (c.longitude - p_lng) ^ 2
  limit 1;
  if v_area is null or v_area not in ('KSAS', 'KSAJS') then
    v_area := 'OTHER';
  end if;

  -- campus may be text or an enum: cast to the column's own type.
  select format_type(a.atttypid, a.atttypmod) into v_type
  from pg_attribute a
  where a.attrelid = 'public.campus_locations'::regclass and a.attname = 'campus' and not a.attisdropped;

  execute format(
    'insert into public.campus_locations (campus, location_name, latitude, longitude, is_active, is_hidden, created_by)
     values ($1::%s, $2, $3, $4, true, false, $5) returning id::text', coalesce(v_type, 'text'))
  into v_id using v_area, v_name, p_lat, p_lng, auth.uid();

  begin
    perform log_activity('place', 'Added New Place: ' || v_name, 'place', v_id,
                         jsonb_build_object('lat', p_lat, 'lng', p_lng, 'area', v_area));
  exception when others then null;   -- students can't log 'place' rows: never block the save
  end;

  return jsonb_build_object('id', v_id, 'name', v_name, 'existing', false);
end $$;
revoke all on function public.add_place(text, double precision, double precision) from public, anon;
grant execute on function public.add_place(text, double precision, double precision) to authenticated;

-- Admin: Hide / Unhide a place. p_kind = 'nexride' (campus_locations id) or
-- 'google' (suggested_places id or Google place id).
create or replace function public.admin_set_place_hidden(p_kind text, p_id text, p_hidden boolean)
returns void
language plpgsql security definer set search_path = public
as $$
declare v_name text;
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Admins only.', hint = 'nexride_user';
  end if;
  if p_kind = 'nexride' then
    update campus_locations
    set is_hidden = p_hidden,
        is_active = case when p_hidden then false
                         else (latitude is not null and longitude is not null) end
    where id::text = p_id
    returning location_name into v_name;
  elsif p_kind = 'google' then
    update suggested_places
    set is_hidden = p_hidden,
        status = case when p_hidden then 'ignored' when status = 'ignored' then 'pending' else status end
    where id::text = p_id or google_place_id = p_id
    returning name into v_name;
  else
    raise exception using message = 'Unknown place type.', hint = 'nexride_user';
  end if;
  if v_name is null then
    raise exception using message = 'This place could not be found.', hint = 'nexride_user';
  end if;
  perform log_activity('place',
    case when p_hidden then 'Hid place: ' else 'Unhid place: ' end || v_name,
    'place', p_id, jsonb_build_object('kind', p_kind, 'hidden', p_hidden));
end $$;
revoke all on function public.admin_set_place_hidden(text, text, boolean) from public, anon;
grant execute on function public.admin_set_place_hidden(text, text, boolean) to authenticated;

-- A hidden Google place is not counted again in "Suggested from Google".
create or replace function public.nx_suggest_place(
  p_place_id text, p_name text, p_address text, p_lat double precision, p_lng double precision)
returns void
language sql security definer set search_path = public
as $$
  insert into suggested_places (google_place_id, name, address, lat, lng)
  values (p_place_id, p_name, p_address, p_lat, p_lng)
  on conflict (google_place_id) do update
    set times_seen = suggested_places.times_seen + case when suggested_places.is_hidden then 0 else 1 end,
        name = excluded.name,
        address = coalesce(excluded.address, suggested_places.address);
$$;
revoke all on function public.nx_suggest_place(text, text, text, double precision, double precision)
  from public, anon, authenticated;
grant execute on function public.nx_suggest_place(text, text, text, double precision, double precision)
  to service_role;


-- ===========================================================================
-- 2. Ride matching along the route
--    (rides.route_points is saved when the Driver offers the ride, from the
--    same Google route used for the KM. search_rides_along already matches:
--    pickup AND drop-off within 500 m of the route, pickup before drop-off,
--    Gender Safety Rules, free seat. It is updated below only so the fare it
--    shows is the new fare by route segment.)
-- ===========================================================================

-- Length (m) of a route saved as [[lat, lng], …], same maths as nx_route_hit.
create or replace function public.nx_route_len(p_points jsonb)
returns double precision
language plpgsql immutable
as $$
declare
  n   int := coalesce(jsonb_array_length(p_points), 0);
  kx  double precision;
  ky  double precision := 110540;
  i   int;
  acc double precision := 0;
  dx double precision; dy double precision;
begin
  if n < 2 then return null; end if;
  kx := 111320 * cos(radians((p_points->0->>0)::double precision));
  for i in 0 .. n - 2 loop
    dx := ((p_points->(i+1)->>1)::double precision - (p_points->i->>1)::double precision) * kx;
    dy := ((p_points->(i+1)->>0)::double precision - (p_points->i->>0)::double precision) * ky;
    acc := acc + sqrt(dx*dx + dy*dy);
  end loop;
  return acc;
end $$;
grant execute on function public.nx_route_len(jsonb) to authenticated;

-- Metres along the saved route → KM along the ride (scaled to the Google KM).
create or replace function public.nx_route_km(p_ride uuid, p_along_m double precision)
returns numeric
language plpgsql stable security definer set search_path = public
as $$
declare
  v_pts jsonb;
  v_km  numeric;
  v_len double precision;
begin
  if p_along_m is null then return null; end if;
  select route_points, distance_km into v_pts, v_km from rides where id = p_ride;
  if v_km is null then return round((p_along_m / 1000)::numeric, 3); end if;
  v_len := nx_route_len(v_pts);
  if v_len is null or v_len <= 0 then return least(round((p_along_m / 1000)::numeric, 3), v_km); end if;
  return greatest(0, least(v_km, round((p_along_m / v_len * v_km)::numeric, 3)));
end $$;
revoke all on function public.nx_route_km(uuid, double precision) from public, anon, authenticated;


-- ===========================================================================
-- 3. Fare by route segment (shared fare)
--    The route is cut at every point where a Passenger gets on or off.
--    For each part:  cost = part KM (rounded) × Fare per KM
--                         + Fare per KM × (Passengers in that part − 1),
--    split equally among the Passengers in the car for that part.
--    Each Passenger pays the sum of their shares, rounded to the sen,
--    never more than riding alone and never more than the fare shown when
--    they joined. Recalculated when someone joins or cancels; locked once
--    the trip starts. Commission = 10% of the total (unchanged).
--
--    Example: A KHAR → PT 6 KM, B KHAR → ZUS 4 KM:
--      KHAR → ZUS 4 KM, A + B: 4 + 1 = RM 5.00 → RM 2.50 each
--      ZUS → PT   2 KM, A:              RM 2.00 → A
--      A RM 4.50, B RM 2.50, Driver RM 7.00, commission RM 0.70.
-- ===========================================================================
alter table public.bookings add column if not exists seg_start_km numeric(8,3);
alter table public.bookings add column if not exists seg_end_km   numeric(8,3);
alter table public.bookings add column if not exists fare_quoted  numeric(10,2);

-- Shares of every accepted Passenger of p_ride (route p_km KM long), plus one
-- extra Passenger from p_new_start to p_new_end KM when p_with_new (that row
-- has booking_id null).
create or replace function public.nx_seg_fares(
  p_ride uuid, p_km numeric,
  p_with_new boolean default false, p_new_start numeric default 0, p_new_end numeric default null)
returns table (booking_id uuid, fare numeric)
language plpgsql stable security definer set search_path = public
as $$
declare
  v_rate numeric := nx_fare_rate();
  v_len  numeric := greatest(coalesce(p_km, 0), 0);
  ids    uuid[] := '{}';
  ss     numeric[] := '{}';
  ee     numeric[] := '{}';
  acc    numeric[] := '{}';
  pts    numeric[];
  b      record;
  i int; j int; n int;
  p numeric; q numeric; k numeric; cost numeric;
begin
  for b in
    select bk.id,
           greatest(0, least(coalesce(bk.seg_start_km, 0), v_len)) as s,
           greatest(0, least(coalesce(bk.seg_end_km, v_len), v_len)) as e
    from bookings bk
    where bk.ride_id = p_ride and bk.status::text in ('accepted', 'completed')
    order by bk.created_at
  loop
    ids := ids || b.id;
    ss  := ss || b.s;
    ee  := ee || greatest(b.e, b.s);
    acc := acc || 0::numeric;
  end loop;
  if p_with_new then
    ids := ids || null::uuid;
    ss  := ss || greatest(0, least(coalesce(p_new_start, 0), v_len));
    ee  := ee || greatest(greatest(0, least(coalesce(p_new_end, v_len), v_len)),
                          greatest(0, least(coalesce(p_new_start, 0), v_len)));
    acc := acc || 0::numeric;
  end if;
  if coalesce(array_length(ids, 1), 0) = 0 then
    return;
  end if;

  -- Cut points: every get-on / get-off point, sorted.
  select array_agg(x order by x) into pts
  from (select distinct unnest(ss || ee) as x) t;

  for i in 1 .. coalesce(array_length(pts, 1), 0) - 1 loop
    p := pts[i];
    q := pts[i + 1];
    if q <= p then continue; end if;
    n := 0;
    for j in 1 .. array_length(ids, 1) loop
      if ss[j] <= p and ee[j] >= q then n := n + 1; end if;
    end loop;
    if n = 0 then continue; end if;          -- Driver alone: nobody pays
    k := round(q - p);                       -- 4.6 → 5, 4.4 → 4
    cost := k * v_rate + v_rate * (n - 1);
    for j in 1 .. array_length(ids, 1) loop
      if ss[j] <= p and ee[j] >= q then acc[j] := acc[j] + cost / n; end if;
    end loop;
  end loop;

  for j in 1 .. array_length(ids, 1) loop
    booking_id := ids[j];
    -- Never more than riding alone (own KM rounded × Fare per KM, at least 1 KM).
    fare := least(round(acc[j], 2), nx_trip_fare(ee[j] - ss[j]));
    fare := greatest(fare, v_rate);          -- at least the 1 KM fare
    return next;
  end loop;
end $$;
revoke all on function public.nx_seg_fares(uuid, numeric, boolean, numeric, numeric) from public, anon, authenticated;

-- What a new Passenger from p_start to p_end KM would pay if they join now.
create or replace function public.nx_seg_quote(p_ride uuid, p_start numeric default 0, p_end numeric default null)
returns numeric
language sql stable security definer set search_path = public
as $$
  select f.fare
  from rides r, nx_seg_fares(r.id, r.distance_km, true, p_start, coalesce(p_end, r.distance_km)) f
  where r.id = p_ride and f.booking_id is null
$$;
revoke all on function public.nx_seg_quote(uuid, numeric, numeric) from public, anon;
grant execute on function public.nx_seg_quote(uuid, numeric, numeric) to authenticated;

-- Full-route Passengers sharing equally (Offer a Ride table, calc_fare,
-- Pick Up Requests): (Own Trip Fare + Fare per KM × (n − 1)) ÷ n, to the sen.
-- RM 6 trip: 1 → 6.00, 2 → 3.50, 3 → 2.67.
create or replace function public.nx_share(p_own numeric, p_n integer)
returns numeric
language sql stable security definer set search_path = public
as $$
  select least(
    coalesce(p_own, 0),
    round((coalesce(p_own, 0) + nx_fare_rate() * (greatest(coalesce(p_n, 1), 1) - 1))
          / greatest(coalesce(p_n, 1), 1), 2)
  )::numeric(10,2)
$$;
revoke all on function public.nx_share(numeric, integer) from public, anon;
grant execute on function public.nx_share(numeric, integer) to authenticated;

-- rides.fare = what the next full-route Passenger would pay now.
create or replace function public.nx_rides_fixed_fare()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  f record;
  v_q numeric;
begin
  if new.distance_km is null then
    if tg_op = 'INSERT' and auth.uid() is not null then
      raise exception using
        message = 'Could not get the route distance. Choose the places again.',
        hint = 'nexride_user';
    end if;
    return new;
  end if;

  select * into f from calc_fare(new.distance_km, 1);
  new.trip_fare := f.trip_fare;
  new.suggested_fare := f.trip_fare;

  if tg_op = 'UPDATE' then
    select x.fare into v_q
    from nx_seg_fares(new.id, new.distance_km, true, 0, new.distance_km) x
    where x.booking_id is null;
  end if;
  new.fare := coalesce(v_q, f.trip_fare);
  return new;
end $$;

drop trigger if exists nx_rides_fixed_fare on public.rides;
create trigger nx_rides_fixed_fare
  before insert or update of distance_km, fare, available_seats, trip_fare on public.rides
  for each row execute function public.nx_rides_fixed_fare();

-- Where a Passenger gets on / off: from their Join Request (along the route)
-- or their "Also On Your Way" ride offer (own drop-off). Others ride the whole
-- route (null = start / end).
create or replace function public._nx_bookings_segment()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  jr record;
  ro record;
  v_pts jsonb;
  h record;
begin
  if new.seg_start_km is not null or new.seg_end_km is not null then
    return new;
  end if;
  select j.pickup_along_m, j.dropoff_along_m into jr
  from join_requests j
  where j.ride_id = new.ride_id and j.passenger_id = new.passenger_id and j.status = 'pending'
  order by j.created_at desc limit 1;
  if found and jr.dropoff_along_m is not null then
    new.seg_start_km := nx_route_km(new.ride_id, jr.pickup_along_m);
    new.seg_end_km   := nx_route_km(new.ride_id, jr.dropoff_along_m);
    return new;
  end if;

  begin
    select o.dropoff_location_id::text as dropoff_id into ro
    from ride_offers o
    where o.ride_id = new.ride_id and o.passenger_id = new.passenger_id
      and coalesce(o.along_route, false) and o.dropoff_location_id is not null
    order by o.created_at desc limit 1;
    if found and ro.dropoff_id is not null then
      select route_points into v_pts from rides where id = new.ride_id;
      select * into h from nx_route_hit(v_pts,
        (select latitude::double precision from campus_locations where id::text = ro.dropoff_id),
        (select longitude::double precision from campus_locations where id::text = ro.dropoff_id));
      if h.along_m is not null then
        new.seg_start_km := 0;
        new.seg_end_km := nx_route_km(new.ride_id, h.along_m);
      end if;
    end if;
  exception when others then null;   -- ride_offers columns missing: whole route
  end;
  return new;
end $$;
drop trigger if exists nx_bookings_segment on public.bookings;
create trigger nx_bookings_segment
  before insert on public.bookings
  for each row execute function public._nx_bookings_segment();

-- Join Requests: the fare shown is the fare by route segment.
create or replace function public._nx_join_requests_fare()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare v_q numeric;
begin
  v_q := nx_seg_quote(new.ride_id,
                      nx_route_km(new.ride_id, new.pickup_along_m),
                      nx_route_km(new.ride_id, new.dropoff_along_m));
  if v_q is not null then
    new.fare_shown := v_q;
  end if;
  return new;
end $$;
drop trigger if exists nx_join_requests_fare on public.join_requests;
create trigger nx_join_requests_fare
  before insert on public.join_requests
  for each row execute function public._nx_join_requests_fare();

-- Recalculate every share when a Passenger joins or cancels. Locked once the
-- trip starts. Never more than the fare shown when that Passenger joined
-- (fare_quoted); after a cancel a share can go back up, but not above it.
create or replace function public.nx_ride_reshare(p_ride uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  r   rides%rowtype;
  x   record;
  v_q numeric;
begin
  select * into r from rides where id = p_ride;
  if not found or r.distance_km is null then
    return;
  end if;
  if coalesce(r.trip_status, 'scheduled') in ('started', 'completed')
     or coalesce(r.status::text, '') in ('completed', 'cancelled', 'expired') then
    return;   -- locked
  end if;

  -- rides.fare = the next full-route Passenger's fare (trigger recalculates).
  update rides set trip_fare = trip_fare where id = p_ride;

  for x in
    select f.booking_id, f.fare, b.fare_quoted, b.fare_locked
    from nx_seg_fares(p_ride, r.distance_km) f
    join bookings b on b.id = f.booking_id
    where b.status::text = 'accepted'
  loop
    v_q := coalesce(x.fare_quoted, x.fare_locked, x.fare);
    update bookings
    set fare_quoted = v_q,
        fare_locked = least(x.fare, v_q)
    where id = x.booking_id
      and (fare_quoted is distinct from v_q or fare_locked is distinct from least(x.fare, v_q));
  end loop;
end $$;
revoke all on function public.nx_ride_reshare(uuid) from public, anon, authenticated;

-- Rides Passing By: same matching as before, fare = fare by route segment.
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

-- Ride Details / Booking Confirmed: my own fare (or my estimate before I join).
create or replace function public.my_ride_fare(p_ride uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  bk record;
begin
  select b.id, b.fare_locked, b.seg_start_km, b.seg_end_km into bk
  from bookings b
  where b.ride_id = p_ride and b.passenger_id = auth.uid() and b.status::text in ('pending', 'accepted', 'completed')
  order by b.created_at desc limit 1;
  if found and bk.fare_locked is not null then
    return jsonb_build_object('fare', bk.fare_locked, 'booked', true,
                              'part_route', bk.seg_start_km is not null or bk.seg_end_km is not null);
  end if;
  return jsonb_build_object('fare', nx_seg_quote(p_ride, 0, null), 'booked', false, 'part_route', false);
end $$;
revoke all on function public.my_ride_fare(uuid) from public, anon;
grant execute on function public.my_ride_fare(uuid) to authenticated;

-- One-time: fare_quoted for Passengers already booked, then the new fares.
update public.bookings set fare_quoted = fare_locked
where fare_quoted is null and fare_locked is not null and status::text in ('accepted', 'completed');

update public.bookings b
set seg_start_km = nx_route_km(b.ride_id, j.pickup_along_m),
    seg_end_km   = nx_route_km(b.ride_id, j.dropoff_along_m)
from public.join_requests j
where j.booking_id = b.id and b.seg_start_km is null and b.seg_end_km is null
  and j.dropoff_along_m is not null;

do $$
declare v_ride record;
begin
  for v_ride in
    select id from rides
    where distance_km is not null and coalesce(status::text, '') in ('available', 'full')
      and coalesce(trip_status, 'scheduled') not in ('started', 'completed')
  loop
    perform nx_ride_reshare(v_ride.id);
  end loop;
end $$;


-- ===========================================================================
-- 4. Flexible seats
--    The Driver chooses 1–6 Seats for each ride (no seat field in Car
--    Details any more) and can "Edit Seats" until the trip starts, never
--    below the Passengers already accepted.
-- ===========================================================================
alter table public.rides drop constraint if exists rides_seats_offered_check;
alter table public.rides add constraint rides_seats_offered_check check (seats_offered between 1 and 6);

-- A new ride: seats offered = the free seats it starts with (1–6).
create or replace function public._nx_rides_seats_insert()
returns trigger
language plpgsql
as $$
begin
  if new.available_seats is not null and new.available_seats between 1 and 6 then
    new.seats_offered := new.available_seats;
  end if;
  new.seats_offered := least(6, greatest(1, coalesce(new.seats_offered, 1)));
  return new;
end $$;
drop trigger if exists nx_rides_seats_insert on public.rides;
create trigger nx_rides_seats_insert
  before insert on public.rides
  for each row execute function public._nx_rides_seats_insert();

-- Car Details no longer asks for seats: every vehicle row gets 6 (the most a
-- ride can offer; Pick Up Requests uses it as its limit).
do $$
begin
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'vehicles' and column_name = 'seat_capacity') then
    execute 'alter table public.vehicles alter column seat_capacity drop not null';
    execute 'alter table public.vehicles alter column seat_capacity set default 6';
    -- The seat field is gone from Car Details, so no hidden old limit stays behind.
    begin
      execute 'update public.vehicles set seat_capacity = 6 where seat_capacity is distinct from 6';
    exception when others then
      raise notice 'vehicles seat_capacity not updated: %', sqlerrm;
    end;
    begin
      execute 'alter table public.vehicles drop constraint if exists vehicles_seat_capacity_check';
    exception when others then null;
    end;
  end if;
end $$;

-- Driver: Edit Seats (until Start Trip).
create or replace function public.set_ride_seats(p_ride uuid, p_seats integer)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  r rides%rowtype;
  v_taken int;
  v_free int;
begin
  select * into r from rides where id = p_ride for update;
  if not found or r.driver_id <> auth.uid() then
    raise exception using message = 'This ride could not be found.', hint = 'nexride_user';
  end if;
  -- "Start Trip" in the app moves trip_status on from 'scheduled'.
  if coalesce(r.trip_status, 'scheduled') <> 'scheduled'
     or coalesce(r.status::text, '') in ('completed', 'cancelled', 'expired') then
    raise exception using message = 'Seats can''t be changed after the trip starts.', hint = 'nexride_user';
  end if;
  if p_seats is null or p_seats < 1 then
    raise exception using message = 'Offer at least 1 Seat.', hint = 'nexride_user';
  end if;
  if p_seats > 6 then
    raise exception using message = 'A ride can have up to 6 Seats.', hint = 'nexride_user';
  end if;
  select count(*) into v_taken from bookings
  where ride_id = p_ride and status::text = 'accepted';
  if p_seats < v_taken then
    raise exception using
      message = 'You already accepted ' || v_taken || ' Passenger' || case when v_taken = 1 then '' else 's' end
                || '. Seats can''t be fewer than that.',
      hint = 'nexride_user';
  end if;
  v_free := p_seats - v_taken;
  update rides
  set seats_offered = p_seats,
      available_seats = v_free,
      status = case
                 when v_free > 0 and status::text = 'full' then 'available'
                 when v_free = 0 and status::text = 'available' then 'full'
                 else status end
  where id = p_ride;
  begin
    perform log_activity('trip', 'Edited Seats to ' || p_seats, 'ride', p_ride::text,
                         jsonb_build_object('seats', p_seats, 'accepted', v_taken), 'driver');
  exception when others then null;
  end;
  return jsonb_build_object('seats_offered', p_seats, 'available_seats', v_free, 'accepted', v_taken);
end $$;
revoke all on function public.set_ride_seats(uuid, integer) from public, anon;
grant execute on function public.set_ride_seats(uuid, integer) to authenticated;


notify pgrst, 'reload schema';
