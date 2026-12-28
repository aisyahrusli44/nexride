-- ===========================================================================
-- Item 64 – Shared fare + RM 1 Shared Ride Fee per Passenger
--   * Trip KM rounded to whole KM (4.6 → 5). Full fare = KM × RM 1.
--   * Route cut at every Passenger's get-on / get-off point (whole KM). Each
--     part costs part KM × RM 1, split equally among the Passengers in it.
--   * Ride with 2 or more Passengers: EACH Passenger also pays a RM 1 Shared
--     Ride Fee. Riding alone: solo fare only, no fee.
--   * Each fare = its parts + fee, rounded UP to the next RM 0.50, never more
--     than riding alone, at least RM 0.50.
--   * Never more than the fare shown when that Passenger booked
--     (bookings.fare_quoted). After a cancel a fare can go back up to that cap
--     (nx_ride_reshare, unchanged). Locked at Start Trip (unchanged).
--   * Commission 10% of the total (Item 56f flow, unchanged).
-- Run after 2027_01_02_a. Safe to run again.
--
-- Expected:
--   9 KM full route: 1P 9.00 (9) | 2P 5.50 (11) | 3P 4.00 (12) | 4P 3.50 (14) | 5P 3.00 (15) | 6P 2.50 (15)
--   8 KM: A 8.00 → +B 5.00 each (10) → +C to 3 KM: A 4.50, B 4.50, C 2.00 (11)
--         → C cancels: 5.00 each → B cancels: A 8.00
--   9 KM, ZUS at 4 KM: A 9.00 → +B KHAR→ZUS: A 8.00, B 3.00 → +C ZUS→PT: A 5.50, B 3.00, C 3.50
--         → +D KHAR→PT: A 4.00, B 2.50, C 3.00, D 4.00 (13.50)
-- ===========================================================================

-- RM 1 Shared Ride Fee per Passenger when 2 or more Passengers share.
create or replace function public.nx_shared_fee()
returns numeric
language sql immutable
as $$ select 1.00::numeric $$;
grant execute on function public.nx_shared_fee() to authenticated;

create or replace function public.nx_seg_fares(
  p_ride uuid, p_km numeric,
  p_with_new boolean default false, p_new_start numeric default 0, p_new_end numeric default null)
returns table (booking_id uuid, fare numeric)
language plpgsql stable security definer set search_path = public
as $$
declare
  v_rate numeric := nx_fare_rate();
  v_len  numeric := greatest(round(coalesce(p_km, 0)), 1);
  ids    uuid[] := '{}';
  ss     numeric[] := '{}';
  ee     numeric[] := '{}';
  acc    numeric[] := '{}';
  pts    numeric[];
  b      record;
  i int; j int; n int;
  v_all  int;
  v_fee  numeric;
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
  v_all := coalesce(array_length(ids, 1), 0);
  if v_all = 0 then
    return;
  end if;
  -- Shared Ride Fee: only when the ride has 2 or more Passengers.
  v_fee := case when v_all >= 2 then nx_shared_fee() else 0 end;

  select array_agg(x order by x) into pts
  from (select distinct unnest(ss || ee) as x) t;

  for i in 1 .. coalesce(array_length(pts, 1), 0) - 1 loop
    p := pts[i];
    q := pts[i + 1];
    if q <= p then continue; end if;
    n := 0;
    for j in 1 .. v_all loop
      if ss[j] <= p and ee[j] >= q then n := n + 1; end if;
    end loop;
    if n = 0 then continue; end if;          -- Driver alone: nobody pays
    k := q - p;                              -- whole KM
    cost := k * v_rate;
    for j in 1 .. v_all loop
      if ss[j] <= p and ee[j] >= q then acc[j] := acc[j] + cost / n; end if;
    end loop;
  end loop;

  for j in 1 .. v_all loop
    booking_id := ids[j];
    -- Part shares + RM 1 fee, rounded UP to RM 0.50, never more than riding alone.
    fare := least(nx_up50(acc[j] + v_fee), nx_trip_fare(ee[j] - ss[j]));
    fare := greatest(fare, 0.50);
    return next;
  end loop;
end $$;
revoke all on function public.nx_seg_fares(uuid, numeric, boolean, numeric, numeric) from public, anon, authenticated;

-- Everyone on the whole route (Offer a Ride table, calc_fare, Fare Preview,
-- Pick Up Requests): Trip Fare ÷ n + RM 1 (n ≥ 2), rounded up to RM 0.50,
-- never more than riding alone.
create or replace function public.nx_share(p_own numeric, p_n integer)
returns numeric
language sql stable security definer set search_path = public
as $$
  select least(
    coalesce(p_own, 0),
    greatest(
      nx_up50(coalesce(p_own, 0) / greatest(coalesce(p_n, 1), 1)
              + case when coalesce(p_n, 1) >= 2 then nx_shared_fee() else 0 end),
      least(coalesce(p_own, 0), 0.50))
  )::numeric(10,2)
$$;
revoke all on function public.nx_share(numeric, integer) from public, anon;
grant execute on function public.nx_share(numeric, integer) to authenticated;

-- Re-share every ride that has not started, so open bookings use the new
-- fare now (each still capped at the fare shown when they booked).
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
--   → 9.00/9 · 5.50/11 · 4.00/12 · 3.50/14 · 3.00/15 · 2.50/15
--   select n, each_pays, driver_collects, commission from public.calc_fare(9, 3) , (select 3 n) x;
--   → 4.00 / 12.00 / 1.20
