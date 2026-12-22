-- ===========================================================================
-- NexRide, item 38: full trip flow
--
--   1. rides.trip_status + on_the_way_at / arrived_at (started_at and
--      completed_at already exist and are kept)
--   2. Keep trip_status in step with the old status column (auto-expire,
--      cancel, older app versions)
--   3. ride_locations: one live position per ride + RLS + realtime
--   4. set_trip_status(): the only way to move a trip forward, with pushes
--   5. trip_passengers(): passengers of a ride for its driver and passengers
--   6. Auto-expire job also deletes old trip locations (no new cron)
--   7. How to test
--
-- Run once in the SQL Editor. Safe to run again.
-- Needs: 2026_12_12_b_expire_job.sql and 2026_12_13_b_push_notifications.sql
-- (nx_notify, nx_push, nx_first_name, nx_ride_route).
-- ===========================================================================


-- ===========================================================================
-- 0. Check the earlier scripts were run (stops here with a clear message
--    instead of failing halfway).
-- ===========================================================================
do $$
declare
  f text;
  v_missing text[] := '{}';
begin
  foreach f in array array['nx_is_driver_of', 'nx_notify', 'nx_push', 'nx_first_name',
                           'nx_ride_route', 'start_ride', 'complete_ride']
  loop
    if not exists (
      select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname = f
    ) then
      v_missing := v_missing || f;
    end if;
  end loop;

  if not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in ('expire_stale_items', 'nx_expire_stale_base')
  ) then
    v_missing := v_missing || 'expire_stale_items'::text;
  end if;

  if array_length(v_missing, 1) > 0 then
    raise exception 'Run the earlier NexRide SQL first. Missing: %', array_to_string(v_missing, ', ')
      using hint = 'nx_is_driver_of: 2026_12_11_fixes.sql · nx_notify + expire_stale_items: '
                || '2026_12_12_b_expire_job.sql · nx_push, nx_first_name, nx_ride_route: '
                || '2026_12_13_b_push_notifications.sql';
  end if;
end $$;


-- ===========================================================================
-- 1. rides: trip_status + timestamps
-- ===========================================================================
alter table public.rides
  add column if not exists trip_status   text not null default 'scheduled',
  add column if not exists on_the_way_at timestamptz,
  add column if not exists arrived_at    timestamptz,
  add column if not exists started_at    timestamptz,
  add column if not exists completed_at  timestamptz;

alter table public.rides drop constraint if exists rides_trip_status_check;
alter table public.rides add constraint rides_trip_status_check
  check (trip_status in ('scheduled', 'on_the_way', 'arrived', 'started',
                         'completed', 'cancelled', 'expired'));

-- Rides that already exist get the matching trip status.
update public.rides r set trip_status = case
    when r.status = 'completed' or r.completed_at is not null then 'completed'
    when r.status = 'cancelled' then 'cancelled'
    when r.status = 'expired'   then 'expired'
    when r.started_at is not null then 'on_the_way'
    else 'scheduled'
  end
where r.trip_status = 'scheduled';


-- ===========================================================================
-- 2. Keep trip_status in step with the existing status column.
--    The auto-expire job, cancel_driver_ride, start_ride and complete_ride
--    keep working exactly as before; this only follows them.
-- ===========================================================================
create or replace function public.nx_rides_trip_sync()
returns trigger
language plpgsql
as $$
begin
  if new.status = 'expired' and new.trip_status not in ('completed') then
    new.trip_status := 'expired';
  elsif new.status = 'cancelled' and new.trip_status not in ('completed') then
    new.trip_status := 'cancelled';
  elsif (new.status = 'completed' or new.completed_at is not null)
        and new.trip_status <> 'completed' then
    new.trip_status  := 'completed';
    new.completed_at := coalesce(new.completed_at, now());
  elsif new.started_at is not null and new.trip_status = 'scheduled' then
    -- Older app: "I'm on my way" (start_ride) without set_trip_status.
    new.trip_status   := 'on_the_way';
    new.on_the_way_at := coalesce(new.on_the_way_at, now());
  end if;
  return new;
end;
$$;

drop trigger if exists nx_rides_trip_sync on public.rides;
create trigger nx_rides_trip_sync
  before update on public.rides
  for each row execute function public.nx_rides_trip_sync();


-- ===========================================================================
-- 3. ride_locations: driver's live position, one row per ride
-- ===========================================================================
create table if not exists public.ride_locations (
  ride_id    uuid primary key references public.rides (id) on delete cascade,
  driver_id  uuid not null references auth.users (id) on delete cascade,
  lat        double precision not null,
  lng        double precision not null,
  heading    double precision,
  speed_mps  double precision,
  accuracy_m double precision,
  updated_at timestamptz not null default now()
);

alter table public.ride_locations enable row level security;
grant select, insert, update on public.ride_locations to authenticated;

-- Passenger with an accepted booking on this ride (not pending).
create or replace function public.nx_is_accepted_passenger_of(p_ride uuid)
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from bookings b
    where b.ride_id = p_ride
      and b.passenger_id = auth.uid()
      and b.status in ('accepted', 'completed')
  );
$$;
grant execute on function public.nx_is_accepted_passenger_of(uuid) to authenticated;

-- Location is only written while the trip is running.
create or replace function public.nx_trip_is_live(p_ride uuid)
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from rides r
    where r.id = p_ride and r.trip_status in ('on_the_way', 'arrived', 'started')
  );
$$;
grant execute on function public.nx_trip_is_live(uuid) to authenticated;

drop policy if exists "nexride driver inserts ride location" on public.ride_locations;
create policy "nexride driver inserts ride location" on public.ride_locations
  for insert to authenticated
  with check (driver_id = auth.uid()
              and public.nx_is_driver_of(ride_id)
              and public.nx_trip_is_live(ride_id));

drop policy if exists "nexride driver updates ride location" on public.ride_locations;
create policy "nexride driver updates ride location" on public.ride_locations
  for update to authenticated
  using (driver_id = auth.uid() and public.nx_is_driver_of(ride_id))
  with check (driver_id = auth.uid()
              and public.nx_is_driver_of(ride_id)
              and public.nx_trip_is_live(ride_id));

drop policy if exists "nexride trip reads ride location" on public.ride_locations;
create policy "nexride trip reads ride location" on public.ride_locations
  for select to authenticated
  using (public.nx_is_driver_of(ride_id)
         or public.nx_is_accepted_passenger_of(ride_id));

-- Realtime on ride_locations and rides (trip_status changes).
do $$
declare t text;
begin
  foreach t in array array['ride_locations', 'rides']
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
-- 4. set_trip_status(p_ride, p_status)
--    Only the ride's driver. Order: scheduled → on_the_way → arrived →
--    started → completed. Tapping the same step twice does nothing.
-- ===========================================================================
create or replace function public.set_trip_status(p_ride uuid, p_status text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_order constant text[] := array['scheduled', 'on_the_way', 'arrived', 'started', 'completed'];
  r       rides%rowtype;
  v_cur   int;
  v_next  int;
  v_name  text;
  v_title text;
  v_body  text;
  v_route text;
  b       record;
begin
  select * into r from rides where id = p_ride for update;
  if not found then
    raise exception 'This ride could not be found.';
  end if;
  if r.driver_id is distinct from auth.uid() then
    raise exception 'Only the driver of this ride can do this.';
  end if;
  if r.trip_status in ('cancelled', 'expired') or r.status in ('cancelled', 'expired') then
    raise exception 'This ride was cancelled or has expired.';
  end if;

  v_cur  := array_position(v_order, r.trip_status);
  v_next := array_position(v_order, p_status);
  if v_next is null then
    raise exception 'Unknown trip status: %', p_status;
  end if;
  if v_next = v_cur then
    return jsonb_build_object('trip_status', r.trip_status, 'changed', false);
  end if;
  if v_next <> v_cur + 1 then
    raise exception 'Trip steps go in order. This trip is now "%".', r.trip_status;
  end if;

  if p_status = 'on_the_way' then
    -- Existing logic first (sets started_at / status, same checks as before).
    if r.started_at is null then
      perform public.start_ride(p_ride_id => p_ride);
    end if;
    update rides set trip_status = 'on_the_way',
                     on_the_way_at = coalesce(on_the_way_at, now())
    where id = p_ride;

  elsif p_status = 'arrived' then
    update rides set trip_status = 'arrived', arrived_at = now() where id = p_ride;

  elsif p_status = 'started' then
    update rides set trip_status = 'started', started_at = now() where id = p_ride;

  elsif p_status = 'completed' then
    -- Existing logic (ride + bookings completed, ratings open, eco stats).
    if r.status <> 'completed' then
      perform public.complete_ride(p_ride_id => p_ride);
    end if;
    update rides set trip_status = 'completed',
                     completed_at = coalesce(completed_at, now())
    where id = p_ride;
  end if;

  -- Tell every accepted passenger (push + bell).
  v_name  := nx_first_name(r.driver_id);
  v_route := nx_ride_route(p_ride);
  v_title := case p_status
    when 'on_the_way' then v_name || ' is on the way'
    when 'arrived'    then v_name || ' has arrived'
    when 'started'    then 'Your trip has started'
    when 'completed'  then 'You''ve arrived'
  end;
  v_body := case p_status
    when 'on_the_way' then 'Pickup at ' || coalesce(r.pickup_location, 'your pickup') || '. Tap to track the car.'
    when 'arrived'    then 'Meet ' || v_name || ' at ' || coalesce(r.pickup_location, 'the pickup') || '.'
    when 'started'    then v_route || '. Tap to follow the trip.'
    when 'completed'  then 'Tap to pay and rate ' || v_name || '.'
  end;

  for b in
    select id, passenger_id from bookings
    where ride_id = p_ride and status in ('accepted', 'completed')
  loop
    -- A failed bell or push never stops the trip step.
    begin
      perform nx_notify(b.passenger_id, v_title, v_body, 'trip_' || p_status, b.id);
    exception when others then
      raise warning 'set_trip_status notify failed: %', sqlerrm;
    end;
    begin
      perform nx_push(
        array[b.passenger_id], v_title, v_body,
        'trip_' || p_status, 'booking',
        case when p_status = 'completed' then 'arrived' else 'track' end,
        b.id::text, false, 'android'
      );
    exception when others then
      raise warning 'set_trip_status push failed: %', sqlerrm;
    end;
  end loop;

  return jsonb_build_object('trip_status', p_status, 'changed', true);
end;
$$;

revoke all on function public.set_trip_status(uuid, text) from public, anon;
grant execute on function public.set_trip_status(uuid, text) to authenticated;


-- ===========================================================================
-- 5. trip_passengers(p_ride): accepted passengers of a ride.
--    Driver: everyone with payment details. Passenger: names and photos of
--    the others, payment only for themselves.
-- ===========================================================================
create or replace function public.trip_passengers(p_ride uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  v_driver boolean := public.nx_is_driver_of(p_ride);
begin
  if not v_driver and not public.nx_is_accepted_passenger_of(p_ride) then
    raise exception 'You are not on this ride.';
  end if;

  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'booking_id',     b.id,
      'passenger_id',   b.passenger_id,
      'name',           coalesce(p.full_name, 'Passenger'),
      'avatar_url',     p.avatar_url,
      'gender',         p.gender,
      'is_me',          b.passenger_id = auth.uid(),
      'payment_status', case when v_driver or b.passenger_id = auth.uid() then b.payment_status end,
      'payment_method', case when v_driver or b.passenger_id = auth.uid() then b.payment_method end,
      'payment_proof_path', case when v_driver then b.payment_proof_path end
    ) order by b.created_at)
    from bookings b
    left join profiles p on p.id = b.passenger_id
    where b.ride_id = p_ride and b.status in ('accepted', 'completed')
  ), '[]'::jsonb);
end;
$$;

revoke all on function public.trip_passengers(uuid) from public, anon;
grant execute on function public.trip_passengers(uuid) to authenticated;


-- ===========================================================================
-- 6. Auto-expire job also deletes trip locations 24 h after the trip ended.
--    No new cron: the existing job 'nexride-expire-stale' keeps calling
--    expire_stale_items(). The current function is kept as
--    nx_expire_stale_base() and the new expire_stale_items() runs it, then
--    the delete. Running this file again does not wrap it twice.
-- ===========================================================================
do $$
begin
  if not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'nx_expire_stale_base'
  ) then
    alter function public.expire_stale_items() rename to nx_expire_stale_base;
  end if;
end $$;

create or replace function public.expire_stale_items()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_result  jsonb;
  v_deleted int;
begin
  v_result := public.nx_expire_stale_base();

  delete from ride_locations l
  using rides r
  where r.id = l.ride_id
    and (
      (r.trip_status = 'completed' and coalesce(r.completed_at, l.updated_at) < now() - interval '24 hours')
      or (r.trip_status in ('cancelled', 'expired') and l.updated_at < now() - interval '24 hours')
    );
  get diagnostics v_deleted = row_count;

  return v_result || jsonb_build_object('trip_locations_deleted', v_deleted);
end;
$$;

revoke all on function public.expire_stale_items() from public, anon, authenticated;
revoke all on function public.nx_expire_stale_base() from public, anon, authenticated;


-- ===========================================================================
-- 7. How to test (driver account A, passenger account B with an accepted booking)
-- ===========================================================================
-- Columns and table:
--   select id, status, trip_status, on_the_way_at, arrived_at, started_at, completed_at
--   from public.rides order by created_at desc limit 5;
--   select * from public.ride_locations;
--
-- Realtime is on:
--   select tablename from pg_publication_tables
--   where pubname = 'supabase_realtime' and tablename in ('rides', 'ride_locations');
--
-- Cron still calls the same function (should list trip_locations_deleted):
--   select public.expire_stale_items();


-- ===========================================================================
-- 8. Access + make the API see the new functions straight away
-- ===========================================================================
grant execute on function public.set_trip_status(uuid, text) to authenticated;
notify pgrst, 'reload schema';
