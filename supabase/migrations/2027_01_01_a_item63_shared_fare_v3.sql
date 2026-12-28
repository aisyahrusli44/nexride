-- Item 63 – New Shared Fare: NO "+RM 1 per extra Passenger" any more.
--   * Trip KM rounded to whole KM (4.6 → 5). Full fare = KM × RM 1 (Fare per KM).
--   * Route cut at every Passenger's get-on / get-off point (whole KM). Each
--     part costs part KM × RM 1, split equally among the Passengers in it.
--   * Each fare = sum of its parts, rounded UP to the next RM 0.50, never more
--     than riding alone and never more than the fare shown when booking.
--   * Recalculated on join / cancel before Start Trip, locked after.
--   * Commission = 10% of the total (unchanged, taken at End Trip).
-- Replaces the RM 0.10 rounding of 2026_12_31_f (run this one after it, or
-- instead of it). Safe to run again.
--
-- Expected:
--   9 KM, everyone full route: 1P 9.00 | 2P 4.50 | 3P 3.00 | 4P 2.50 (10) | 5P 2.00 (10) | 6P 1.50 (9)
--   8 KM: d02 8.00 → + d03: 4.00 each → + d04 to 3 KM: d02 3.50, d03 3.50, d04 1.00 (total 8.00, commission 0.80)
--   6 KM: A to the end, B off at 4 KM: A 4.00, B 2.00 (total 6.00)

create or replace function public.nx_up50(p numeric)
returns numeric
language sql immutable set search_path = public
as $$
  -- round(x, 4) first so 0.3333333333 × 3 = 1.0000000001 does not become 1.50
  select (ceil(round(coalesce(p, 0), 4) * 2) / 2)::numeric(10,2)
$$;
grant execute on function public.nx_up50(numeric) to authenticated;

create or replace function public.nx_seg_fares(
  p_ride uuid, p_km numeric,
  p_with_new boolean default false, p_new_start numeric default 0, p_new_end numeric default null)
returns table (booking_id uuid, fare numeric)
language plpgsql stable security definer set search_path = public
as $$
declare
  v_rate numeric := nx_fare_rate();
  -- Whole KM everywhere: ride length and every get-on / get-off point are
  -- rounded (4.6 → 5), so the parts always add up to the full Trip Fare.
  v_len  numeric := greatest(round(coalesce(p_km, 0)), 1);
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
           greatest(0, least(round(coalesce(bk.seg_start_km, 0)), v_len)) as s,
           greatest(0, least(round(coalesce(bk.seg_end_km, v_len)), v_len)) as e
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
    ss  := ss || greatest(0, least(round(coalesce(p_new_start, 0)), v_len));
    ee  := ee || greatest(greatest(0, least(round(coalesce(p_new_end, v_len)), v_len)),
                          greatest(0, least(round(coalesce(p_new_start, 0)), v_len)));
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
    k := q - p;                              -- whole KM
    cost := k * v_rate;                      -- no extra RM per Passenger
    for j in 1 .. array_length(ids, 1) loop
      if ss[j] <= p and ee[j] >= q then acc[j] := acc[j] + cost / n; end if;
    end loop;
  end loop;

  for j in 1 .. array_length(ids, 1) loop
    booking_id := ids[j];
    -- Rounded UP to the next RM 0.50 (2.25 → 2.50), never more than riding alone.
    fare := least(nx_up50(acc[j]), nx_trip_fare(ee[j] - ss[j]));
    fare := greatest(fare, 0.50);            -- at least RM 0.50
    return next;
  end loop;
end $$;
revoke all on function public.nx_seg_fares(uuid, numeric, boolean, numeric, numeric) from public, anon, authenticated;

-- Everyone on the whole route (Offer a Ride table, calc_fare, Pick Up Requests):
-- Trip Fare ÷ Passengers, rounded up to RM 0.50, never more than riding alone.
create or replace function public.nx_share(p_own numeric, p_n integer)
returns numeric
language sql stable security definer set search_path = public
as $$
  select least(
    coalesce(p_own, 0),
    greatest(nx_up50(coalesce(p_own, 0) / greatest(coalesce(p_n, 1), 1)), least(coalesce(p_own, 0), 0.50))
  )::numeric(10,2)
$$;
revoke all on function public.nx_share(numeric, integer) from public, anon;
grant execute on function public.nx_share(numeric, integer) to authenticated;

-- Driver's Join Request screen: "Now / If Accepted" by route segment.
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
  v_s numeric; v_e numeric;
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

  -- Fares by route segment, now and if this Passenger is accepted.
  v_s := nx_route_km(r.id, q.pickup_along_m);
  v_e := nx_route_km(r.id, q.dropoff_along_m);
  for bk in
    select b.id, b.passenger_id, b.fare_locked, p.full_name,
           (select f.fare from nx_seg_fares(r.id, r.distance_km) f where f.booking_id = b.id) as f_now,
           (select f.fare from nx_seg_fares(r.id, r.distance_km, true, v_s, v_e) f where f.booking_id = b.id) as f_new
    from bookings b left join profiles p on p.id = b.passenger_id
    where b.ride_id = r.id and b.status::text = 'accepted'
    order by b.created_at
  loop
    v_share_now := coalesce(bk.fare_locked, bk.f_now);
    v_share_new := least(v_share_now, coalesce(bk.f_new, v_share_now));
    v_coll_now := v_coll_now + v_share_now;
    v_coll_new := v_coll_new + v_share_new;
    v_now := v_now || jsonb_build_object('name', coalesce(bk.full_name, 'Passenger'),
                                         'now', v_share_now, 'if_accepted', v_share_new, 'is_new', false);
  end loop;
  v_join_share := least(coalesce(q.fare_shown, 999999),
                        coalesce(nx_seg_quote(r.id, v_s, v_e),
                                 nx_share(least(nx_trip_fare(q.own_km), v_trip), v_pax + 1)));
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

-- Re-share every ride that has not started, so open bookings get the new
-- formula now. Started / completed rides stay locked. New fares are never
-- higher than the old ones, and never above the fare shown when booking.
do $$
declare r record;
begin
  for r in
    select id from rides
    where coalesce(trip_status, 'scheduled') not in ('started', 'completed')
      and coalesce(status::text, '') not in ('completed', 'cancelled', 'expired')
      and distance_km is not null
  loop
    begin
      perform public.nx_ride_reshare(r.id);
    exception when others then
      raise notice 'reshare %: %', r.id, sqlerrm;
    end;
  end loop;
end $$;

notify pgrst, 'reload schema';

-- Check:
--   select n, each_pays, driver_collects from generate_series(1, 6) n, public.calc_fare(9, n);
--   → 9.00/9 · 4.50/9 · 3.00/9 · 2.50/10 · 2.00/10 · 1.50/9
--   select public.nx_up50(2.25), public.nx_up50(1.8), public.nx_up50(3.5);   → 2.50, 2.00, 3.50
