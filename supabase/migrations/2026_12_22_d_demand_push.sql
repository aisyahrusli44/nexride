-- ===========================================================================
-- NexRide, item 46: Smart Demand HIGH → one push to verified drivers
--
-- When one route (same pickup → same destination, same 2-hour window, today)
-- reaches High (6 or more open ride requests), every verified driver gets
-- ONE push:
--   "High Demand Near You"
--   "6 Passengers need a ride from <pickup> to <destination> around 5:00 PM.
--    Offer a ride now."
-- Tapping it opens Offer ride with pickup, destination and hour filled in.
--
--   - Drivers only: profiles.is_verified_driver = true, never admins, never
--     the students who made those requests.
--   - Drivers who already offer a ride on that route in that window are left
--     out.
--   - Once per route per window: the new table demand_alerts remembers what
--     was sent (asked for in item 46).
--   - The 2-hour windows are the same as the Smart Demand screen
--     (7–9 AM, 9–11 AM, … : odd hour + the next hour).
--
-- Replaces the item 34 version of _push_demand (which sent "High demand:
-- A → B" once per day). Needs 2026_12_13_b_push_notifications.sql.
-- Run once in the SQL Editor. Safe to run again.
-- ===========================================================================


-- ===========================================================================
-- 1. demand_alerts: one row per route + window that was already announced
-- ===========================================================================
create table if not exists public.demand_alerts (
  travel_date              date        not null,
  pickup_location_id       text        not null,
  destination_location_id  text        not null default '',
  slot                     integer     not null,   -- first hour of the 2-hour window
  requests                 integer     not null,
  drivers_told             integer     not null default 0,
  sent_at                  timestamptz not null default now(),
  primary key (travel_date, pickup_location_id, destination_location_id, slot)
);

-- Server only: no policies, so the app can't read or write it.
alter table public.demand_alerts enable row level security;
revoke all on public.demand_alerts from anon, authenticated;


-- ===========================================================================
-- 2. The trigger function (same trigger name as item 34)
-- ===========================================================================
create or replace function public._push_demand()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_tz     constant text := 'Asia/Kuala_Lumpur';
  v_today  date := (now() at time zone v_tz)::date;
  v_hour   int;
  v_slot   int;
  v_count  int;
  v_from   text;
  v_to     text;
  v_when   text;
  v_title  text := 'High Demand Near You';
  v_body   text;
  v_users  uuid[];
  v_start  timestamptz;
  v_end    timestamptz;
  v_dest   text := coalesce(new.destination_location_id::text, '');
begin
  if new.status::text <> 'open' or new.travel_date <> v_today
     or new.departure_time is null or new.pickup_location_id is null then
    return new;
  end if;

  -- Same 2-hour windows as the Smart Demand screen.
  v_hour := extract(hour from new.departure_time)::int;
  v_slot := case when v_hour % 2 = 1 then v_hour else greatest(v_hour - 1, 1) end;

  select count(*) into v_count
  from public.ride_requests q
  where q.status::text = 'open'
    and q.travel_date = v_today
    and q.pickup_location_id = new.pickup_location_id
    and coalesce(q.destination_location_id::text, '') = v_dest
    and (case when extract(hour from q.departure_time)::int % 2 = 1
              then extract(hour from q.departure_time)::int
              else greatest(extract(hour from q.departure_time)::int - 1, 1) end) = v_slot;
  if v_count < 6 then
    return new;
  end if;

  -- Once per route per window: only the first insert gets through.
  insert into public.demand_alerts
    (travel_date, pickup_location_id, destination_location_id, slot, requests)
  values (v_today, new.pickup_location_id::text, v_dest, v_slot, v_count)
  on conflict do nothing;
  if not found then
    return new;
  end if;

  select location_name into v_from from public.campus_locations where id = new.pickup_location_id;
  select location_name into v_to   from public.campus_locations where id = new.destination_location_id;
  v_when := ltrim(to_char(make_time(v_slot, 0, 0), 'HH12:MI AM'), '0');
  v_body := v_count || ' Passengers need a ride from ' || coalesce(v_from, 'Pickup')
            || ' to ' || coalesce(v_to, 'your destination') || ' around ' || v_when
            || '. Offer a ride now.';

  -- The window in real time, to find drivers already offering it.
  v_start := (v_today + make_time(v_slot, 0, 0)) at time zone v_tz;
  v_end   := v_start + interval '2 hours';

  select array_agg(p.id) into v_users
  from public.profiles p
  where coalesce(p.is_verified_driver, false)
    and coalesce(p.role::text, '') <> 'admin'
    -- not the students asking for this ride
    and not exists (
      select 1 from public.ride_requests q
      where q.passenger_id = p.id and q.status::text = 'open'
        and q.travel_date = v_today
        and q.pickup_location_id = new.pickup_location_id
        and coalesce(q.destination_location_id::text, '') = v_dest)
    -- not drivers who already offer this route in this window
    and not exists (
      select 1 from public.rides r
      where r.driver_id = p.id
        and r.pickup_location_id = new.pickup_location_id
        and coalesce(r.destination_location_id::text, '') = v_dest
        and r.departure_time >= v_start and r.departure_time < v_end
        and coalesce(r.status::text, '') not in ('cancelled', 'expired', 'completed'));

  if v_users is null then
    return new;
  end if;

  update public.demand_alerts set drivers_told = cardinality(v_users)
  where travel_date = v_today and pickup_location_id = new.pickup_location_id::text
    and destination_location_id = v_dest and slot = v_slot;

  -- Bell (Notifications screen) + push. Tap → Offer ride, filled in.
  perform public.nx_notify(u, v_title, v_body, 'demand', null) from unnest(v_users) u;
  perform public.nx_push(
    v_users, v_title, v_body,
    'demand', 'reminders', 'offer',
    new.pickup_location_id::text || '|' || v_dest || '|' || v_slot,
    false, 'android');
  return new;
exception when others then
  raise warning '_push_demand: %', sqlerrm;   -- never block the request
  return new;
end $$;

drop trigger if exists push_demand on public.ride_requests;
create trigger push_demand
  after insert on public.ride_requests
  for each row execute function public._push_demand();


notify pgrst, 'reload schema';


-- ===========================================================================
-- How to check
-- ===========================================================================
-- What was announced today:
--   select * from public.demand_alerts order by sent_at desc;
-- Routes close to High right now:
--   select * from public.demand_requests_today() where requests >= 4;
-- Send again for a route (test): delete its row, then add one more request.
--   delete from public.demand_alerts where travel_date = current_date;
