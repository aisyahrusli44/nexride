-- ===========================================================================
-- NexRide, item 52 · Part 1: FIXED FARE (the server is the source of truth)
--
--   1. Helper nx_allow_value(): adds a value to a status column (enum or
--      CHECK list). Used by later parts too.
--   2. calc_fare(p_distance_km, p_passengers): one row
--        km_rounded      normal rounding (5.4 → 5, 5.5 → 6), at least 1
--        trip_fare       km_rounded × app_settings.fare_per_km
--        each_pays       ceil(trip_fare / passengers) to the next RM 1
--        driver_collects each_pays × passengers
--        commission      round(driver_collects × commission_rate / 100, 2)
--        driver_earns    driver_collects − commission
--   3. rides.trip_fare (new column). rides.fare is now set ONLY by the
--      server: the share the NEXT passenger would pay
--      (ceil(trip_fare / (accepted + 1))). Drivers can't enter or edit it.
--   4. bookings.fare_locked (new column): the share shown when the
--      passenger booked. It can only stay or go down as more passengers
--      join, and it is locked when booking closes (trip starts).
--
-- Needs: 2026_12_24_settings_activity_log.sql (app_settings).
-- Run once in the SQL Editor. Safe to run again.
-- ===========================================================================


-- ===========================================================================
-- 1. nx_allow_value(table, column, value)
-- ===========================================================================
create or replace function public.nx_allow_value(p_table text, p_column text, p_value text)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_enum text;
  c      record;
  def    text;
begin
  select udt_name into v_enum
  from information_schema.columns
  where table_schema = 'public' and table_name = p_table and column_name = p_column
    and data_type = 'USER-DEFINED';
  if v_enum is not null then
    execute format('alter type public.%I add value if not exists %L', v_enum, p_value);
    return;
  end if;

  for c in
    select conname, pg_get_constraintdef(oid) as d
    from pg_constraint
    where contype = 'c'
      and conrelid = format('public.%I', p_table)::regclass
      and pg_get_constraintdef(oid) ~ ('(^|[^a-z_])' || p_column || '([^a-z_]|$)')
      and pg_get_constraintdef(oid) ilike '%ARRAY[%'
  loop
    if c.d ilike '%''' || p_value || '''%' then
      continue;
    end if;
    def := regexp_replace(c.d, 'ARRAY\[', 'ARRAY[' || quote_literal(p_value) || '::text, ');
    execute format('alter table public.%I drop constraint %I', p_table, c.conname);
    execute format('alter table public.%I add constraint %I %s', p_table, c.conname, def);
  end loop;
end $$;

revoke all on function public.nx_allow_value(text, text, text) from public, anon, authenticated;


-- ===========================================================================
-- 2. calc_fare
-- ===========================================================================
create or replace function public.calc_fare(p_distance_km numeric, p_passengers integer)
returns table (
  km_rounded      integer,
  trip_fare       numeric,
  each_pays       numeric,
  driver_collects numeric,
  commission      numeric,
  driver_earns    numeric
)
language plpgsql stable security definer set search_path = public
as $$
declare
  v_rate numeric := 1.00;
  v_comm numeric := 10;
  v_n    integer := greatest(coalesce(p_passengers, 1), 1);
begin
  select coalesce(s.fare_per_km, 1.00), coalesce(s.commission_rate, 10)
  into v_rate, v_comm
  from app_settings s limit 1;
  v_rate := coalesce(v_rate, 1.00);
  v_comm := coalesce(v_comm, 10);

  km_rounded      := greatest(round(coalesce(p_distance_km, 0))::integer, 1);
  trip_fare       := round(km_rounded * v_rate, 2);
  each_pays       := ceil(trip_fare / v_n);
  driver_collects := each_pays * v_n;
  commission      := round(driver_collects * v_comm / 100, 2);
  driver_earns    := driver_collects - commission;
  return next;
end $$;

revoke all on function public.calc_fare(numeric, integer) from public, anon;
grant execute on function public.calc_fare(numeric, integer) to authenticated;


-- ===========================================================================
-- 3. Columns
-- ===========================================================================
alter table public.rides    add column if not exists trip_fare   numeric(10,2);
alter table public.bookings add column if not exists fare_locked numeric(10,2);

-- Accepted passengers on a ride (each booking is one seat).
create or replace function public.nx_ride_pax(p_ride uuid)
returns integer
language sql stable security definer set search_path = public
as $$
  select count(*)::integer from bookings
  where ride_id = p_ride and status::text in ('accepted', 'completed');
$$;

revoke all on function public.nx_ride_pax(uuid) from public, anon;
grant execute on function public.nx_ride_pax(uuid) to authenticated;


-- ===========================================================================
-- 4. rides: the server sets trip_fare and fare. A driver's own value for
--    fare is ignored (they can't enter or edit it).
-- ===========================================================================
create or replace function public.nx_rides_fixed_fare()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_pax  integer := 0;
  v_next integer;
  f      record;
begin
  if new.distance_km is null then
    -- Older rides with no distance keep their fare. New rides need one.
    if tg_op = 'INSERT' and auth.uid() is not null then
      raise exception using
        message = 'Could not get the route distance. Choose the places again.',
        hint = 'nexride_user';
    end if;
    return new;
  end if;

  if tg_op = 'UPDATE' then
    v_pax := nx_ride_pax(new.id);
  end if;

  select * into f from calc_fare(new.distance_km, 1);
  new.trip_fare := f.trip_fare;
  new.suggested_fare := f.trip_fare;

  -- The share the next passenger would pay (never above the seats left).
  v_next := greatest(least(v_pax + 1, v_pax + greatest(coalesce(new.available_seats, 0), 0)), 1);
  select * into f from calc_fare(new.distance_km, v_next);
  new.fare := f.each_pays;
  return new;
end $$;

-- suggested_fare already exists on rides (older items); make sure it does.
alter table public.rides add column if not exists suggested_fare numeric(10,2);

drop trigger if exists nx_rides_fixed_fare on public.rides;
create trigger nx_rides_fixed_fare
  before insert or update of distance_km, fare, available_seats, trip_fare on public.rides
  for each row execute function public.nx_rides_fixed_fare();


-- ===========================================================================
-- 5. bookings: lock the share shown at booking; it can only go down.
-- ===========================================================================
create or replace function public.nx_bookings_lock_fare()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if new.fare_locked is null then
    select r.fare into new.fare_locked from rides r where r.id = new.ride_id;
  end if;
  return new;
end $$;

drop trigger if exists nx_bookings_lock_fare on public.bookings;
create trigger nx_bookings_lock_fare
  before insert on public.bookings
  for each row execute function public.nx_bookings_lock_fare();

-- Same share for everyone on the ride: when the number of passengers
-- changes, every accepted share becomes least(locked, new share).
create or replace function public.nx_ride_reshare(p_ride uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_km  numeric;
  v_pax integer;
  v_share numeric;
begin
  select distance_km into v_km from rides where id = p_ride;
  if v_km is null then
    return;
  end if;
  v_pax := nx_ride_pax(p_ride);

  -- rides.fare = share for the next passenger (trigger recalculates).
  update rides set trip_fare = trip_fare where id = p_ride;

  if v_pax > 0 then
    select each_pays into v_share from calc_fare(v_km, v_pax);
    update bookings
    set fare_locked = least(coalesce(fare_locked, v_share), v_share)
    where ride_id = p_ride
      and status::text in ('accepted', 'completed')
      and (fare_locked is null or fare_locked > v_share);
  end if;
end $$;

revoke all on function public.nx_ride_reshare(uuid) from public, anon, authenticated;

create or replace function public.nx_bookings_reshare()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  perform nx_ride_reshare(coalesce(new.ride_id, old.ride_id));
  return null;
exception when others then
  raise warning 'nx_bookings_reshare: %', sqlerrm;   -- never block a booking
  return null;
end $$;

drop trigger if exists nx_bookings_reshare on public.bookings;
create trigger nx_bookings_reshare
  after insert or delete or update of status on public.bookings
  for each row execute function public.nx_bookings_reshare();


-- ===========================================================================
-- 6. One-time: fill trip_fare / fare_locked for rides that are still open.
-- ===========================================================================
do $$
declare
  v_ride record;
begin
  for v_ride in
    select id from rides
    where distance_km is not null
      and coalesce(status::text, '') in ('available', 'full')
  loop
    perform nx_ride_reshare(v_ride.id);
  end loop;

  update bookings bk set fare_locked = rd.fare
  from rides rd
  where rd.id = bk.ride_id and bk.fare_locked is null;
end $$;


-- ===========================================================================
-- 7. Check
-- ===========================================================================
--   select * from public.calc_fare(8.2, 3);   -- 8 · 8.00 · 3 · 9.00 · 0.90 · 8.10
--   select * from public.calc_fare(8.5, 2);   -- 9 · 9.00 · 5 · 10.00 · 1.00 · 9.00
--   select id, distance_km, trip_fare, fare, available_seats from public.rides
--   order by created_at desc limit 5;

grant execute on function public.calc_fare(numeric, integer) to authenticated;
grant execute on function public.nx_ride_pax(uuid) to authenticated;
notify pgrst, 'reload schema';
