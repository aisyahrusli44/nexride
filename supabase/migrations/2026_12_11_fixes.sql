-- ===========================================================================
-- NexRide fixes, 11 Dec 2026. Paste the whole file into the Supabase SQL
-- Editor and run it once. Safe to run again.
--
-- No new tables or columns. It adds: realtime on 4 tables, read policies,
-- one unique index, one chat trigger, and merges duplicate chat threads.
--
--   1. Realtime: notifications, messages, driver_locations, bookings
--   2. Live tracking: driver_locations (one row per ride + who can read it)
--   3. Passenger after accept: can still read the ride + car when it is full
--   4. Chat: one thread per passenger per ride (merge + trigger + index)
--   5. Checks you can run afterwards (read-only)
-- ===========================================================================


-- ===========================================================================
-- 1. Realtime (bell count, chat, live map, booking status update by themselves)
-- ===========================================================================
do $$
declare t text;
begin
  foreach t in array array['notifications', 'messages', 'driver_locations', 'bookings']
  loop
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t
    ) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;


-- ===========================================================================
-- Helpers (security definer, so policies below never loop through RLS)
-- ===========================================================================

-- I have a pending/accepted/completed booking on this ride.
create or replace function public.nx_is_passenger_of(p_ride uuid)
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from bookings b
    where b.ride_id = p_ride
      and b.passenger_id = auth.uid()
      and b.status in ('pending', 'accepted', 'completed')
  );
$$;

-- I am the driver of this ride.
create or replace function public.nx_is_driver_of(p_ride uuid)
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (select 1 from rides r where r.id = p_ride and r.driver_id = auth.uid());
$$;

-- This car is used on a ride where I have an accepted booking.
create or replace function public.nx_rides_in_vehicle(p_vehicle uuid)
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from rides r join bookings b on b.ride_id = r.id
    where r.vehicle_id = p_vehicle
      and b.passenger_id = auth.uid()
      and b.status in ('accepted', 'completed')
  );
$$;

grant execute on function public.nx_is_passenger_of(uuid) to authenticated;
grant execute on function public.nx_is_driver_of(uuid) to authenticated;
grant execute on function public.nx_rides_in_vehicle(uuid) to authenticated;


-- ===========================================================================
-- 2. Live tracking: driver_locations
-- ===========================================================================

-- One row per ride (the app now upserts on ride_id). Keep the newest row.
delete from public.driver_locations d
using public.driver_locations newer
where d.ride_id = newer.ride_id
  and d.ctid <> newer.ctid
  and (coalesce(d.updated_at, 'epoch'), d.ctid)
    < (coalesce(newer.updated_at, 'epoch'), newer.ctid);

create unique index if not exists driver_locations_ride_id_key
  on public.driver_locations (ride_id);

grant select, insert, update, delete on public.driver_locations to authenticated;

-- Driver writes only their own position, only for their own ride.
drop policy if exists "nexride driver writes location" on public.driver_locations;
create policy "nexride driver writes location" on public.driver_locations
  for all to authenticated
  using (driver_id = auth.uid() and public.nx_is_driver_of(ride_id))
  with check (driver_id = auth.uid() and public.nx_is_driver_of(ride_id));

-- Passengers of that ride (and the driver) can see it.
drop policy if exists "nexride passengers read location" on public.driver_locations;
create policy "nexride passengers read location" on public.driver_locations
  for select to authenticated
  using (public.nx_is_passenger_of(ride_id) or public.nx_is_driver_of(ride_id));


-- ===========================================================================
-- 3. Passenger after accept: ride + car stay readable when the ride is full
-- ===========================================================================
drop policy if exists "nexride passengers read booked ride" on public.rides;
create policy "nexride passengers read booked ride" on public.rides
  for select to authenticated
  using (public.nx_is_passenger_of(id));

drop policy if exists "nexride passengers read booked car" on public.vehicles;
create policy "nexride passengers read booked car" on public.vehicles
  for select to authenticated
  using (public.nx_rides_in_vehicle(id));


-- ===========================================================================
-- 4. Chat: one thread per passenger per ride
-- ===========================================================================

-- 4a. Merge: move messages of older bookings (same ride + same passenger,
--     e.g. cancelled then booked again) into the newest active booking.
with ranked as (
  select
    b.id,
    first_value(b.id) over (
      partition by b.ride_id, b.passenger_id
      order by (b.status = 'cancelled'), b.created_at desc
    ) as keep_id
  from public.bookings b
)
update public.messages m
set booking_id = r.keep_id
from ranked r
where m.booking_id = r.id
  and r.id <> r.keep_id;

-- 4b. Every new message goes to that same booking, whatever booking the
--     app sends it with (older app versions included).
create or replace function public.nx_message_to_thread()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare keep uuid;
begin
  select b2.id into keep
  from bookings b1
  join bookings b2 on b2.ride_id = b1.ride_id and b2.passenger_id = b1.passenger_id
  where b1.id = new.booking_id
  order by (b2.status = 'cancelled'), b2.created_at desc
  limit 1;
  if keep is not null then
    new.booking_id := keep;
  end if;
  return new;
end;
$$;

drop trigger if exists nx_message_to_thread on public.messages;
create trigger nx_message_to_thread
  before insert on public.messages
  for each row execute function public.nx_message_to_thread();

-- 4c. A passenger can't hold two active bookings on the same ride
--     (e.g. double tap on Book). Skipped with a notice if duplicates exist.
do $$
begin
  if exists (
    select 1 from public.bookings
    where status in ('pending', 'accepted')
    group by ride_id, passenger_id
    having count(*) > 1
  ) then
    raise notice 'Skipped bookings_one_active_per_passenger: duplicates exist. Run check 5b.';
  else
    create unique index if not exists bookings_one_active_per_passenger
      on public.bookings (ride_id, passenger_id)
      where status in ('pending', 'accepted');
  end if;
end $$;

notify pgrst, 'reload schema';


-- ===========================================================================
-- 5. Checks (read-only). Run one at a time if you want to see the results.
-- ===========================================================================

-- 5a. Same place saved twice (Find ride now searches both, but you may want
--     to delete the extra one in the admin Places page).
-- select campus, lower(trim(location_name)) as place, count(*), array_agg(id)
-- from public.campus_locations
-- group by 1, 2 having count(*) > 1;

-- 5b. Passengers with 2 active bookings on one ride.
-- select ride_id, passenger_id, array_agg(id || ':' || status)
-- from public.bookings where status in ('pending', 'accepted')
-- group by 1, 2 having count(*) > 1;

-- 5c. Smart fare for some real pairs, from the Google route cache
--     (fare = km x RM 1.00, 2 decimals, min RM 1, max RM 50).
-- select f.location_name as pickup, t.location_name as destination,
--        round(c.distance_m / 1000.0, 1) as km,
--        least(50, greatest(1, round(round(c.distance_m / 1000.0, 1) * 1.00, 2))) as fare_rm
-- from public.route_cache c
-- join public.campus_locations f on f.id = c.from_location_id
-- join public.campus_locations t on t.id = c.to_location_id
-- order by f.location_name, t.location_name;

-- 5d. Database functions that still write "rider" in notification text
--     (send me the names and I'll update the wording).
-- select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
-- where n.nspname = 'public' and p.prosrc ~* '\mriders?\M';
