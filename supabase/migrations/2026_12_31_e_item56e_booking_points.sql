-- ===========================================================================
-- Item 56e – Each Passenger's own Pickup, Drop and Fare on every page
--
-- The fare rule stays the Item 57 Segment Fare (decided). The existing
-- columns already hold the fare, so no duplicates are added:
--   fare_each        = bookings.fare_locked  (kept up to date by
--                      nx_ride_reshare on every join / cancel, locked at
--                      Start Trip)
--   fare_at_booking  = bookings.fare_quoted  (fare shown when they joined;
--                      the fare never goes above it)
--   own_km           = bookings.own_km
-- New: each booking saves the Passenger's own Pickup / Drop (name + lat/lng),
-- and rides.total_collect / rides.commission keep the Driver's totals.
--   · Normal booking      → ride start / end, own_km = ride KM
--   · Join Request        → the Passenger's own points + own KM
--   · Also On Your Way    → own pickup + own drop-off (ride offer)
-- Safe to run again. Ends with notify pgrst.
-- ===========================================================================

alter table public.bookings add column if not exists pickup_name text;
alter table public.bookings add column if not exists pickup_lat  double precision;
alter table public.bookings add column if not exists pickup_lng  double precision;
alter table public.bookings add column if not exists drop_name   text;
alter table public.bookings add column if not exists drop_lat    double precision;
alter table public.bookings add column if not exists drop_lng    double precision;
alter table public.bookings add column if not exists own_km      numeric(8,2);
alter table public.bookings add column if not exists fare_quoted numeric(10,2);

alter table public.rides add column if not exists total_collect numeric(10,2);
alter table public.rides add column if not exists commission    numeric(10,2);


-- 1. Fill a booking's own points ----------------------------------------------
-- p_jr_any: also use an accepted Join Request (for the one-time back-fill).
create or replace function public.nx_booking_points(p_ride uuid, p_passenger uuid, p_jr_any boolean default false)
returns table (pickup_name text, pickup_lat double precision, pickup_lng double precision,
               drop_name text, drop_lat double precision, drop_lng double precision, own_km numeric)
language plpgsql stable security definer set search_path = public
as $$
declare
  r  rides%rowtype;
  jr record;
  ro record;
  a  record;
  b  record;
begin
  select * into r from rides where id = p_ride;
  if not found then return; end if;

  -- Join Request (along the route)
  select j.pickup_id, j.dropoff_id, j.pickup_name, j.dropoff_name, j.own_km into jr
  from join_requests j
  where j.ride_id = p_ride and j.passenger_id = p_passenger
    and (j.status = 'pending' or (p_jr_any and j.status = 'accepted'))
  order by j.created_at desc limit 1;
  if found then
    select * into a from nx_place(jr.pickup_id);
    select * into b from nx_place(jr.dropoff_id);
    pickup_name := coalesce(jr.pickup_name, a.name);
    pickup_lat := a.lat; pickup_lng := a.lng;
    drop_name := coalesce(jr.dropoff_name, b.name);
    drop_lat := b.lat; drop_lng := b.lng;
    own_km := jr.own_km;
    return next; return;
  end if;

  -- "Also On Your Way" ride offer (own pickup + own drop-off)
  begin
    select o.pickup_location_id, o.pickup_name, o.dropoff_location_id, o.dropoff_name, o.own_km into ro
    from ride_offers o
    where o.ride_id = p_ride and o.passenger_id = p_passenger
    order by o.created_at desc limit 1;
    if found then
      select * into a from nx_place(ro.pickup_location_id);
      pickup_name := coalesce(ro.pickup_name, a.name, r.pickup_location);
      pickup_lat := a.lat; pickup_lng := a.lng;
      if ro.dropoff_location_id is not null then
        select * into b from nx_place(ro.dropoff_location_id);
        drop_name := coalesce(ro.dropoff_name, b.name);
        drop_lat := b.lat; drop_lng := b.lng;
        own_km := coalesce(ro.own_km, r.distance_km);
      else
        select * into b from nx_place(r.destination_location_id::text);
        drop_name := r.destination; drop_lat := b.lat; drop_lng := b.lng;
        own_km := r.distance_km;
      end if;
      return next; return;
    end if;
  exception when others then null;   -- older ride_offers without these columns
  end;

  -- Normal booking: the whole ride
  select * into a from nx_place(r.pickup_location_id::text);
  select * into b from nx_place(r.destination_location_id::text);
  pickup_name := r.pickup_location; pickup_lat := a.lat; pickup_lng := a.lng;
  drop_name := r.destination;       drop_lat := b.lat;   drop_lng := b.lng;
  own_km := r.distance_km;
  return next;
end $$;
revoke all on function public.nx_booking_points(uuid, uuid, boolean) from public, anon, authenticated;

create or replace function public._nx_bookings_points()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare p record;
begin
  if new.pickup_name is not null and new.drop_name is not null then
    return new;
  end if;
  select * into p from nx_booking_points(new.ride_id, new.passenger_id, false);
  if found then
    new.pickup_name := coalesce(new.pickup_name, p.pickup_name);
    new.pickup_lat  := coalesce(new.pickup_lat,  p.pickup_lat);
    new.pickup_lng  := coalesce(new.pickup_lng,  p.pickup_lng);
    new.drop_name   := coalesce(new.drop_name,   p.drop_name);
    new.drop_lat    := coalesce(new.drop_lat,    p.drop_lat);
    new.drop_lng    := coalesce(new.drop_lng,    p.drop_lng);
    new.own_km      := coalesce(new.own_km,      round(p.own_km, 2));
  end if;
  return new;
exception when others then
  raise warning '_nx_bookings_points: %', sqlerrm;   -- never blocks a booking
  return new;
end $$;

drop trigger if exists nx_bookings_points on public.bookings;
create trigger nx_bookings_points
  before insert on public.bookings
  for each row execute function public._nx_bookings_points();

-- One-time back-fill for existing bookings.
do $$
declare bk record; p record;
begin
  for bk in select id, ride_id, passenger_id from bookings where pickup_name is null or drop_name is null loop
    select * into p from nx_booking_points(bk.ride_id, bk.passenger_id, true);
    if found then
      update bookings
      set pickup_name = coalesce(pickup_name, p.pickup_name),
          pickup_lat  = coalesce(pickup_lat,  p.pickup_lat),
          pickup_lng  = coalesce(pickup_lng,  p.pickup_lng),
          drop_name   = coalesce(drop_name,   p.drop_name),
          drop_lat    = coalesce(drop_lat,    p.drop_lat),
          drop_lng    = coalesce(drop_lng,    p.drop_lng),
          own_km      = coalesce(own_km,      round(p.own_km, 2))
      where id = bk.id;
    end if;
  end loop;
end $$;


-- 2. Driver totals: rides.total_collect + rides.commission --------------------
-- Sum of every riding Passenger's fare (fare_locked). Frozen once the trip is
-- completed (the wallet takes the commission at End Trip as before).
create or replace function public.nx_ride_totals(p_ride uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_total numeric;
  v_rate  numeric := coalesce((select commission_rate from app_settings limit 1), 10);
begin
  if exists (select 1 from rides where id = p_ride and trip_status = 'completed') then
    return;
  end if;
  select coalesce(sum(coalesce(fare_locked, 0)), 0) into v_total
  from bookings where ride_id = p_ride and status::text in ('accepted', 'completed');
  update rides
  set total_collect = round(v_total, 2),
      commission    = round(v_total * v_rate / 100, 2)
  where id = p_ride
    and (total_collect is distinct from round(v_total, 2)
         or commission is distinct from round(v_total * v_rate / 100, 2));
end $$;
revoke all on function public.nx_ride_totals(uuid) from public, anon, authenticated;

create or replace function public._nx_bookings_totals()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  perform nx_ride_totals(coalesce(new.ride_id, old.ride_id));
  return null;
exception when others then
  raise warning '_nx_bookings_totals: %', sqlerrm;
  return null;
end $$;

-- "zz_" so it runs after the re-share trigger has updated fare_locked.
drop trigger if exists zz_nx_bookings_totals on public.bookings;
create trigger zz_nx_bookings_totals
  after insert or delete or update of status, fare_locked on public.bookings
  for each row execute function public._nx_bookings_totals();

do $$
declare v record;
begin
  for v in select id from rides where coalesce(trip_status, 'scheduled') <> 'completed' loop
    perform nx_ride_totals(v.id);
  end loop;
end $$;


-- 3. trip_passengers: + each Passenger's own Pickup / Drop / KM ---------------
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
      'booking_status', b.status::text,
      'pickup_name',    b.pickup_name,
      'drop_name',      b.drop_name,
      'own_km',         b.own_km,
      'fare_locked',    case when v_driver or b.passenger_id = auth.uid() then b.fare_locked end,
      'payment_status', case when v_driver or b.passenger_id = auth.uid() then b.payment_status end,
      'payment_method', case when v_driver or b.passenger_id = auth.uid() then b.payment_method end,
      'payment_proof_path', case when v_driver then b.payment_proof_path end
    ) order by b.created_at)
    from bookings b
    left join profiles p on p.id = b.passenger_id
    where b.ride_id = p_ride
      and (b.status::text in ('accepted', 'completed')
           or (v_driver and b.status::text = 'no_show'))
  ), '[]'::jsonb);
end;
$$;
revoke all on function public.trip_passengers(uuid) from public, anon;
grant execute on function public.trip_passengers(uuid) to authenticated;


-- 4. Realtime on bookings (pages refresh without reopening) -------------------
do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public'
                   and tablename = 'bookings') then
    alter publication supabase_realtime add table public.bookings;
  end if;
exception when others then
  raise notice 'Realtime for bookings: %', sqlerrm;
end $$;

-- ---------------------------------------------------------------------------
-- Admin web: Ride History uses the same stored values (own Pickup / Drop,
-- own fare, driver total = rides.total_collect).
-- ---------------------------------------------------------------------------
create or replace function public.admin_ride_people(p_ride uuid)
returns table (user_id uuid, name text, role text, pickup text, dropoff text, fare numeric,
               payment_status text, booking_status text)
language plpgsql stable security definer set search_path = public
as $$
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Admins only.', hint = 'nexride_user';
  end if;
  return query
  select r.driver_id, d.full_name, 'Driver'::text, r.pickup_location, r.destination,
         null::numeric, null::text, coalesce(r.trip_status, r.status::text)
  from rides r left join profiles d on d.id = r.driver_id where r.id = p_ride
  union all
  select b.passenger_id, p.full_name, 'Passenger'::text,
         coalesce(nullif(b.pickup_name, ''), q.pickup_name, r.pickup_location),
         coalesce(nullif(b.drop_name, ''), q.dropoff_name, r.destination),
         coalesce(b.fare_locked, r.fare), b.payment_status::text,
         case when b.driver_no_show then 'driver_no_show' else b.status::text end
  from bookings b
  join rides r on r.id = b.ride_id
  left join profiles p on p.id = b.passenger_id
  left join join_requests q on q.booking_id = b.id
  where b.ride_id = p_ride;
end $$;
revoke all on function public.admin_ride_people(uuid) from public, anon;
grant execute on function public.admin_ride_people(uuid) to authenticated;

create or replace function public.admin_user_rides(p_user uuid)
returns table (ride_id uuid, ride_code text, departure_time timestamptz, route text,
               role_label text, fare numeric, status text)
language plpgsql stable security definer set search_path = public
as $$
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Admins only.', hint = 'nexride_user';
  end if;
  return query
  select * from (
    select r.id, upper(left(r.id::text, 8)), r.departure_time,
           coalesce(r.pickup_location, '') || ' → ' || coalesce(r.destination, ''),
           'Driver · ' || nx_ride_pax(r.id) || ' Passenger' || case when nx_ride_pax(r.id) = 1 then '' else 's' end,
           coalesce(r.total_collect,
             (select coalesce(sum(coalesce(b.fare_locked, r.fare)), 0) from bookings b
              where b.ride_id = r.id and b.status::text in ('accepted', 'completed'))),
           coalesce(nullif(r.trip_status, 'scheduled'), r.status::text)
    from rides r where r.driver_id = p_user
    union all
    select r.id, upper(left(r.id::text, 8)), r.departure_time,
           coalesce(nullif(b.pickup_name, ''), r.pickup_location, '') || ' → ' ||
           coalesce(nullif(b.drop_name, ''), r.destination, ''),
           'Passenger · Driver ' || coalesce(split_part(d.full_name, ' ', 1), '-'),
           coalesce(b.fare_locked, r.fare),
           case when b.driver_no_show then 'driver_no_show' else b.status::text end
    from bookings b join rides r on r.id = b.ride_id left join profiles d on d.id = r.driver_id
    where b.passenger_id = p_user
  ) x
  order by 3 desc
  limit 100;
end $$;
revoke all on function public.admin_user_rides(uuid) from public, anon;
grant execute on function public.admin_user_rides(uuid) to authenticated;

notify pgrst, 'reload schema';

-- Check (Segment Fare, 8 KM ride):
--   A alone                     → A RM 8.00                   (total 8.00)
--   B joins full route          → A, B RM 4.50                (total 9.00)
--   C joins first 3 KM          → segments 0–3 KM (A,B,C) RM 5 ÷ 3, 3–8 KM (A,B) RM 6 ÷ 2
--                                 A RM 4.67, C RM 1.67, B RM 4.50 (B never pays more
--                                 than the RM 4.50 shown when B joined)  (total 10.84)
--   select passenger_id, pickup_name, drop_name, own_km, fare_quoted, fare_locked
--   from bookings where ride_id = '<ride id>' order by created_at;
--   select total_collect, commission from rides where id = '<ride id>';
