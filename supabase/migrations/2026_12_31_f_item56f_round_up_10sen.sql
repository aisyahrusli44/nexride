-- Item 56f – Round every Passenger's share UP to the next RM 0.10.
-- Example (8 KM ride, Segment Fare): A RM 4.67 → 4.70, C RM 1.67 → 1.70,
-- B stays RM 4.50 (never more than the fare shown when B joined) → total RM 10.90.
-- Full route: RM 6 trip, 3 Passengers → (6 + 2) ÷ 3 = 2.67 → RM 2.70 each.
-- Safe to run again. Run AFTER 2026_12_31_e_item56e_booking_points.sql.

-- Round UP to RM 0.10. round(x, 4) first so 0.6666666667 × 3 = 2.0000000001
-- does not become 2.10.
create or replace function public.nx_up10(p numeric)
returns numeric
language sql immutable set search_path = public
as $$
  select (ceil(round(coalesce(p, 0), 4) * 10) / 10)::numeric(10,2)
$$;
grant execute on function public.nx_up10(numeric) to authenticated;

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

    -- Rounded UP to the next RM 0.10 (4.67 → 4.70), never more than riding alone.
    fare := least(nx_up10(acc[j]), nx_trip_fare(ee[j] - ss[j]));
    fare := greatest(fare, v_rate);          -- at least the 1 KM fare
    return next;
  end loop;
end $$;
revoke all on function public.nx_seg_fares(uuid, numeric, boolean, numeric, numeric) from public, anon, authenticated;

-- Full-route Passengers sharing equally (Offer a Ride table, calc_fare,
-- Pick Up Requests): (Own Trip Fare + Fare per KM × (n − 1)) ÷ n, rounded up
-- to RM 0.10. RM 6 trip: 1 → 6.00, 2 → 3.50, 3 → 2.70.
create or replace function public.nx_share(p_own numeric, p_n integer)
returns numeric
language sql stable security definer set search_path = public
as $$
  select least(
    coalesce(p_own, 0),
    nx_up10((coalesce(p_own, 0) + nx_fare_rate() * (greatest(coalesce(p_n, 1), 1) - 1))
            / greatest(coalesce(p_n, 1), 1))
  )::numeric(10,2)
$$;
revoke all on function public.nx_share(numeric, integer) from public, anon;
grant execute on function public.nx_share(numeric, integer) to authenticated;

-- Re-share every ride that has not started yet, so open bookings get the new
-- rounding now (started / completed rides stay locked). fare_quoted is kept, so
-- nobody pays more than the fare they saw when they booked.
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
--   select public.nx_up10(4.6666666667), public.nx_up10(1.6666666667), public.nx_up10(4.5);
--   → 4.70, 1.70, 4.50
--   select each_pays from public.calc_fare(6, 3);   → 2.70
