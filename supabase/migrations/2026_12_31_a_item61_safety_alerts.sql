-- ===========================================================================
-- Item 61 – Safety Alerts: a cancellation leaves one male and one female
--
-- When an accepted Passenger cancels (or is removed / declined / no-show)
-- and the car is left with only the Driver + 1 Passenger of the other
-- gender, the trip is NOT blocked. Instead the system saves a Safety Alert
-- for Admin (mobile admin + web admin) and rings the admin bell.
--
-- The joining rules stay the same:
--   · Female Driver: Female Passengers only.
--   · Male Driver: a single Female Passenger waits for a 2nd one
--     ("Waiting for 2nd Female Passenger") before her seat is confirmed.
-- Change: once a Female Passenger's seat was confirmed (2+ Female
-- Passengers were in the ride), she no longer goes back to "Waiting" when
-- the other one cancels. Admin gets a Safety Alert instead.
--
-- Safe to run again. Ends with notify pgrst.
-- ===========================================================================


-- 1. Remember Female Passengers whose seat was confirmed ---------------------
alter table public.bookings
  add column if not exists gender_confirmed boolean not null default false;

-- Already confirmed today: accepted Female Passengers on a Male Driver's ride
-- with 2 or more Female Passengers.
update public.bookings b
set gender_confirmed = true
where b.status::text = 'accepted'
  and not b.gender_confirmed
  and public.nx_gender_of(b.passenger_id) = 'female'
  and (select count(*) from public.bookings x
       where x.ride_id = b.ride_id and x.status::text = 'accepted'
         and public.nx_gender_of(x.passenger_id) = 'female') >= 2;


-- 2. gender_wait: only for a Female Passenger who was never confirmed --------
create or replace function public.nx_gender_sync(p_ride uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_driver uuid;
  v_f int;
begin
  select driver_id into v_driver from rides where id = p_ride;
  if v_driver is null then return; end if;
  if nx_gender_of(v_driver) = 'female' then
    update bookings set gender_wait = false where ride_id = p_ride and gender_wait;
    return;
  end if;

  select count(*) into v_f from bookings b
  where b.ride_id = p_ride and b.status::text = 'accepted'
    and nx_gender_of(b.passenger_id) = 'female';

  if v_f >= 2 then
    -- Rule met: every Female Passenger's seat is confirmed.
    update bookings b set gender_wait = false, gender_confirmed = true
    where b.ride_id = p_ride and b.status::text = 'accepted'
      and nx_gender_of(b.passenger_id) = 'female'
      and (b.gender_wait or not b.gender_confirmed);
  else
    -- One Female Passenger: she waits only if her seat was never confirmed.
    update bookings b set gender_wait = (v_f = 1 and not b.gender_confirmed)
    where b.ride_id = p_ride and b.status::text = 'accepted'
      and nx_gender_of(b.passenger_id) = 'female'
      and b.gender_wait is distinct from (v_f = 1 and not b.gender_confirmed);
  end if;

  update bookings set gender_wait = false
  where ride_id = p_ride and status::text <> 'accepted' and gender_wait;
end $$;
revoke all on function public.nx_gender_sync(uuid) from public, anon, authenticated;


-- 3. Safety Alerts table (admins only) ---------------------------------------
create table if not exists public.safety_alerts (
  id                      uuid primary key default gen_random_uuid(),
  ride_id                 uuid not null,
  driver_id               uuid,
  passenger_id            uuid,          -- the Passenger left in the car
  cancelled_booking_id    uuid unique,   -- one alert per cancellation
  cancelled_passenger_id  uuid,
  cancel_status           text,          -- cancelled / declined / removed / no_show …
  driver_gender           text,
  passenger_gender        text,
  pickup                  text,
  destination             text,
  departure_time          timestamptz,
  reviewed_at             timestamptz,
  reviewed_by             uuid references auth.users (id) on delete set null,
  created_at              timestamptz not null default now()
);
create index if not exists safety_alerts_created_idx
  on public.safety_alerts (created_at desc);
create index if not exists safety_alerts_unreviewed_idx
  on public.safety_alerts (reviewed_at) where reviewed_at is null;

alter table public.safety_alerts enable row level security;

drop policy if exists safety_alerts_admin_select on public.safety_alerts;
create policy safety_alerts_admin_select on public.safety_alerts
  for select to authenticated
  using (exists (select 1 from public.profiles p
                 where p.id = auth.uid() and p.role = 'admin'));

drop policy if exists safety_alerts_admin_update on public.safety_alerts;
create policy safety_alerts_admin_update on public.safety_alerts
  for update to authenticated
  using (exists (select 1 from public.profiles p
                 where p.id = auth.uid() and p.role = 'admin'))
  with check (exists (select 1 from public.profiles p
                      where p.id = auth.uid() and p.role = 'admin'));

revoke all on public.safety_alerts from anon;
grant select, update on public.safety_alerts to authenticated;

do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public'
                   and tablename = 'safety_alerts') then
    alter publication supabase_realtime add table public.safety_alerts;
  end if;
exception when others then
  raise notice 'Realtime for safety_alerts: %', sqlerrm;
end $$;


-- 4. Admin bell: allow type 'safety' -----------------------------------------
alter table public.admin_notifications drop constraint if exists admin_notifications_type_check;
alter table public.admin_notifications add constraint admin_notifications_type_check
  check (type in ('sos', 'driver_verification', 'report', 'payment',
                  'announcement', 'safety')) not valid;


-- 5. Trigger: a cancellation leaves 1 male + 1 female → Safety Alert --------
create or replace function public._nx_bookings_safety_alert()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_old   bookings%rowtype;
  r       rides%rowtype;
  v_left  record;
  v_n     int;
  dg      text;
  pg      text;
  v_id    uuid;
  v_who   text;
  v_when  text;
  v_st    text := 'removed';
begin
  v_old := old;
  -- Only an accepted Passenger leaving the ride.
  if v_old.status::text <> 'accepted' then return null; end if;
  if tg_op = 'UPDATE' then
    v_st := new.status::text;
    if v_st = 'accepted' then return null; end if;
  end if;

  select * into r from rides where id = v_old.ride_id;
  if not found then return null; end if;
  if coalesce(r.trip_status::text, 'scheduled') in ('completed', 'cancelled', 'expired')
     or r.status::text in ('cancelled', 'completed', 'expired') then
    return null;
  end if;

  select count(*) into v_n from bookings
  where ride_id = r.id and status::text = 'accepted';
  if v_n <> 1 then return null; end if;

  select id, passenger_id, gender_wait into v_left from bookings
  where ride_id = r.id and status::text = 'accepted' limit 1;

  dg := nx_gender_of(r.driver_id);
  pg := nx_gender_of(v_left.passenger_id);
  if dg = '' or pg = '' or dg = pg then return null; end if;
  -- Still "Waiting for 2nd Female Passenger": the joining rule handles it.
  if coalesce(v_left.gender_wait, false) then return null; end if;

  insert into safety_alerts (ride_id, driver_id, passenger_id, cancelled_booking_id,
                             cancelled_passenger_id, cancel_status, driver_gender,
                             passenger_gender, pickup, destination, departure_time)
  values (r.id, r.driver_id, v_left.passenger_id, v_old.id, v_old.passenger_id,
          v_st,
          dg, pg, r.pickup_location, r.destination, r.departure_time)
  on conflict (cancelled_booking_id) do nothing
  returning id into v_id;
  if v_id is null then return null; end if;

  begin
    v_who  := coalesce((select nullif(btrim(full_name), '') from profiles where id = v_old.passenger_id), 'A Passenger');
    v_when := to_char(r.departure_time at time zone 'Asia/Kuala_Lumpur', 'DD Mon, HH12:MI AM');
    insert into admin_notifications (type, title, body, link, urgent)
    values ('safety', 'Safety Alert: 1 Male + 1 Female in Car',
            coalesce((select full_name from profiles where id = r.driver_id), 'Driver') || ' (Driver) + '
            || coalesce((select full_name from profiles where id = v_left.passenger_id), 'Passenger')
            || ' · ' || coalesce(r.pickup_location, '?') || ' → ' || coalesce(r.destination, '?')
            || ' · ' || coalesce(v_when, '') || ' · ' || v_who || ' cancelled',
            '/safety-alerts', true);
    perform log_activity('safety', 'Safety Alert: cancellation left 1 male + 1 female in the car',
      'ride', r.id::text,
      jsonb_build_object('alert_id', v_id, 'driver_id', r.driver_id,
                         'passenger_id', v_left.passenger_id,
                         'cancelled_passenger_id', v_old.passenger_id), 'system');
  exception when others then
    raise warning 'safety alert notify: %', sqlerrm;
  end;
  return null;
exception when others then
  raise warning '_nx_bookings_safety_alert: %', sqlerrm;   -- never blocks a cancel
  return null;
end $$;

-- Name sorts after nx_bookings_gender_sync, so gender_wait is up to date.
drop trigger if exists nx_bookings_safety_alert on public.bookings;
create trigger nx_bookings_safety_alert
  after update of status or delete on public.bookings
  for each row execute function public._nx_bookings_safety_alert();


-- 6. Admin: list + mark reviewed ---------------------------------------------
create or replace function public.admin_list_safety_alerts()
returns json
language plpgsql stable security definer set search_path = public
as $$
declare result json;
begin
  if not exists (select 1 from profiles where id = auth.uid() and role = 'admin') then
    raise exception 'Admins only';
  end if;
  select coalesce(json_agg(x order by x.created_at desc), '[]'::json) into result
  from (
    select a.id, a.ride_id, a.created_at, a.reviewed_at, a.cancel_status,
           a.pickup, a.destination, a.departure_time,
           a.driver_id,  d.full_name  as driver_name,  initcap(a.driver_gender)    as driver_gender,
           a.passenger_id, p.full_name as passenger_name, initcap(a.passenger_gender) as passenger_gender,
           a.cancelled_passenger_id, c.full_name as cancelled_name,
           rv.full_name as reviewed_by_name,
           (select json_build_object('model', v.vehicle_model, 'colour', v.color,
                                     'plate', v.registration_number)
            from rides r join vehicles v on v.id = r.vehicle_id
            where r.id = a.ride_id) as vehicle
    from safety_alerts a
    left join profiles d  on d.id  = a.driver_id
    left join profiles p  on p.id  = a.passenger_id
    left join profiles c  on c.id  = a.cancelled_passenger_id
    left join profiles rv on rv.id = a.reviewed_by
    order by a.created_at desc
    limit 200
  ) x;
  return result;
end $$;
revoke all on function public.admin_list_safety_alerts() from public, anon;
grant execute on function public.admin_list_safety_alerts() to authenticated;

create or replace function public.admin_review_safety_alert(p_id uuid)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  if not exists (select 1 from profiles where id = auth.uid() and role = 'admin') then
    raise exception 'Admins only';
  end if;
  update safety_alerts set reviewed_at = now(), reviewed_by = auth.uid()
  where id = p_id and reviewed_at is null;
  if found then
    perform log_activity('safety', 'Safety Alert reviewed', 'safety_alert', p_id::text, '{}'::jsonb);
  end if;
end $$;
revoke all on function public.admin_review_safety_alert(uuid) from public, anon;
grant execute on function public.admin_review_safety_alert(uuid) to authenticated;

notify pgrst, 'reload schema';
