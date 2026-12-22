-- ===========================================================================
-- NexRide, item 41: admin dashboard "Busy Places"
--
-- admin_busy_places(p_period): top 5 pickup places by ride requests in a
-- period (Malaysia time, Asia/Kuala_Lumpur):
--   'today' = 00:00 today → now
--   'week'  = Monday 00:00 this week → now
--   'month' = 1st of this month 00:00 → now
--
-- A "request" is either
--   - a passenger's "Request a ride" (ride_requests, by its pickup), or
--   - a booking request on a ride (bookings, by the ride's pickup).
--     One booking = one request: the same passenger on the same ride counts
--     once, even if the booking was cancelled by the system and made again.
-- Only places in the admin Pickup locations list (campus_locations) count.
--
-- Admins only (profiles.role = 'admin'). Run once; safe to run again.
--
-- Fix (Busy Places "Couldn't load"): place ids are compared and returned as
-- text, so it works whether campus_locations.id is a uuid or a number
-- (a uuid return type failed with "structure of query does not match
-- function result type" when the id is a number). Ends with a schema
-- reload so the API sees the function at once.
-- ===========================================================================

-- "5–6 PM", "11 AM–12 PM", "11 PM–12 AM"
create or replace function public.nx_hour_range(p_hour int)
returns text
language sql immutable
as $$
  with h as (
    select p_hour % 24 as a, (p_hour + 1) % 24 as b
  ), f as (
    select
      case when a % 12 = 0 then 12 else a % 12 end as a12,
      case when b % 12 = 0 then 12 else b % 12 end as b12,
      case when a < 12 then 'AM' else 'PM' end as ap,
      case when b < 12 then 'AM' else 'PM' end as bp
    from h
  )
  select case when ap = bp
              then a12 || '–' || b12 || ' ' || bp
              else a12 || ' ' || ap || '–' || b12 || ' ' || bp end
  from f;
$$;

drop function if exists public.admin_busy_places(text);

create or replace function public.admin_busy_places(p_period text default 'today')
returns table (
  place_id     text,     -- campus_locations.id as text (uuid or number)
  place_name   text,
  area         text,     -- KSAS | KSAJS | Town
  lat          double precision,
  lng          double precision,
  requests     integer,
  peak_label   text,     -- "Peak 5–6 PM" / "Peak Fri, 5–6 PM" / "Peak Weekdays, 7–8 AM"
  period_total integer   -- all requests in the period (all places)
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_tz    constant text := 'Asia/Kuala_Lumpur';
  v_local timestamp := now() at time zone v_tz;
  v_from  timestamptz;
begin
  if not exists (
    select 1 from public.profiles where id = auth.uid() and role = 'admin'
  ) then
    raise exception 'Admins only';
  end if;

  v_from := case lower(coalesce(p_period, 'today'))
    when 'week'  then date_trunc('week',  v_local)   -- Monday 00:00
    when 'month' then date_trunc('month', v_local)
    else              date_trunc('day',   v_local)
  end at time zone v_tz;

  return query
  with ev as (
    -- Passenger "Request a ride"
    select q.pickup_location_id::text as pid, q.created_at::timestamptz as t_at
    from ride_requests q
    where q.created_at >= v_from
      and q.pickup_location_id is not null
    union all
    -- Booking requests: one per passenger per ride
    select x.pid, x.t_at
    from (
      select distinct on (b.ride_id, b.passenger_id)
             r.pickup_location_id::text as pid, b.created_at::timestamptz as t_at
      from bookings b
      join rides r on r.id = b.ride_id
      where b.created_at >= v_from
        and r.pickup_location_id is not null
      order by b.ride_id, b.passenger_id, b.created_at
    ) x
  ),
  e as (   -- only places in the Pickup locations list, in Malaysia time
    select ev.pid,
           extract(isodow from ev.t_at at time zone v_tz)::int as dow,  -- 1 Mon … 7 Sun
           extract(hour   from ev.t_at at time zone v_tz)::int as hr
    from ev
    join campus_locations c on c.id::text = ev.pid
  ),
  tot as (select count(*)::int as n from e),
  per as (
    select e.pid, count(*)::int as n
    from e group by e.pid
    order by n desc
    limit 5
  ),
  -- busiest hour (today) or busiest weekday + hour (week / month)
  slot as (
    select e.pid, e.dow, e.hr, count(*)::int as n
    from e join per using (pid)
    group by e.pid, e.dow, e.hr
  ),
  hour_tot as (
    select s.pid, s.hr, sum(s.n)::int as n
    from slot s group by s.pid, s.hr
  ),
  best_hour as (
    select distinct on (h.pid) h.pid, h.hr, h.n
    from hour_tot h
    order by h.pid, h.n desc, h.hr
  ),
  best_slot as (
    select distinct on (s.pid) s.pid, s.dow, s.hr, s.n
    from slot s
    order by s.pid, s.n desc, s.dow, s.hr
  ),
  weekdays as (   -- at the busiest hour, are Mon–Fri all within 80% of the top day?
    select b.pid,
           bool_and(coalesce(d.n, 0) >= 0.8 * b.n) as all_close
    from best_slot b
    cross join generate_series(1, 5) as wd(dow)
    left join slot d on d.pid = b.pid and d.hr = b.hr and d.dow = wd.dow
    group by b.pid
  )
  select
    c.id::text,
    c.location_name::text,
    case upper(coalesce(c.campus::text, ''))
      when 'KSAS'  then 'KSAS'
      when 'KSAJS' then 'KSAJS'
      else 'Town'
    end,
    c.latitude::double precision,
    c.longitude::double precision,
    p.n::integer,
    case
      when lower(coalesce(p_period, 'today')) not in ('week', 'month')
        then 'Peak ' || nx_hour_range(bh.hr)
      when w.all_close
        then 'Peak Weekdays, ' || nx_hour_range(bs.hr)
      when lower(p_period) = 'week'
        then 'Peak ' || (array['Mon','Tue','Wed','Thu','Fri','Sat','Sun'])[bs.dow]
             || ', ' || nx_hour_range(bs.hr)
      else 'Peak ' || (array['Mondays','Tuesdays','Wednesdays','Thursdays','Fridays','Saturdays','Sundays'])[bs.dow]
             || ', ' || nx_hour_range(bs.hr)
    end,
    (select n from tot)::integer
  from per p
  join campus_locations c on c.id::text = p.pid
  left join best_hour bh on bh.pid = p.pid
  left join best_slot bs on bs.pid = p.pid
  left join weekdays w on w.pid = p.pid
  order by p.n desc, c.location_name;
end;
$$;

revoke all on function public.admin_busy_places(text) from public, anon;
grant execute on function public.admin_busy_places(text) to authenticated;

-- Make the API pick up the new function straight away.
notify pgrst, 'reload schema';

-- Test (signed in as an admin in the web console, or in the SQL Editor
-- after `set request.jwt.claims` — easiest is to open the dashboard):
-- select * from public.admin_busy_places('today');
-- select * from public.admin_busy_places('week');
-- select * from public.admin_busy_places('month');
-- select public.nx_hour_range(17), public.nx_hour_range(11), public.nx_hour_range(23);
--   → 5–6 PM | 11 AM–12 PM | 11 PM–12 AM
