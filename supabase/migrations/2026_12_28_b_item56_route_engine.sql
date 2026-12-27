-- Item 56: Google Maps Route Engine + Seats question in Offer a Ride.
-- Run once in the Supabase SQL Editor. Safe to run again.
--
-- 1. route_cache: the existing place-pair cache (used by google-proxy) gets
--    the route-engine columns: id, cache_key (unique), encoded_polyline,
--    waypoint_order, created_at. Route-engine rows store their cache_key in
--    from_location_id too, so the old primary key keeps working and
--    google-proxy is not affected. Only the service role (Edge Functions)
--    writes; signed-in users read. Rows older than 30 days are deleted daily.
-- 2. suggested_places: places Google found along routes, for the admin
--    "Suggested from Google" tab. Admins read/update; Edge Function inserts.
-- 3. rides: seats_offered (1-4) + route_distance_m / route_duration_s /
--    route_polyline. A booking or an Accept is refused with "This Ride Is
--    Full" when the confirmed Passengers already equal seats_offered
--    (a trigger on bookings, so the booking, ride-offer and Join Request
--    RPCs all get the same check).

-- ===========================================================================
-- 1. route_cache
-- ===========================================================================
alter table public.route_cache add column if not exists id uuid not null default gen_random_uuid();
alter table public.route_cache add column if not exists cache_key text;
alter table public.route_cache add column if not exists encoded_polyline text;
alter table public.route_cache add column if not exists waypoint_order int[];
alter table public.route_cache add column if not exists created_at timestamptz not null default now();

create unique index if not exists route_cache_id_key on public.route_cache (id);
create unique index if not exists route_cache_cache_key_key on public.route_cache (cache_key);

alter table public.route_cache enable row level security;
drop policy if exists "route_cache read" on public.route_cache;
create policy "route_cache read" on public.route_cache
  for select to authenticated using (true);
-- No insert / update / delete policies: only the service role writes.
revoke insert, update, delete on public.route_cache from anon, authenticated;
grant select on public.route_cache to authenticated;
grant all on public.route_cache to service_role;

-- Daily at 3:00 AM Malaysia time (19:00 UTC): delete rows older than 30 days.
do $$
begin
  perform cron.unschedule(jobid) from cron.job where jobname = 'nexride-route-cache-cleanup';
  perform cron.schedule('nexride-route-cache-cleanup', '0 19 * * *',
    $job$delete from public.route_cache
         where coalesce(updated_at, created_at) < now() - interval '30 days'$job$);
exception when others then
  raise notice 'pg_cron not available: %', sqlerrm;
end $$;

-- ===========================================================================
-- 2. suggested_places
-- ===========================================================================
create table if not exists public.suggested_places (
  id uuid primary key default gen_random_uuid(),
  google_place_id text unique not null,
  name text not null,
  address text,
  lat double precision,
  lng double precision,
  times_seen int not null default 1,
  status text not null default 'pending' check (status in ('pending', 'added', 'ignored')),
  created_at timestamptz not null default now()
);
create index if not exists suggested_places_status_idx
  on public.suggested_places (status, times_seen desc);

alter table public.suggested_places enable row level security;
drop policy if exists "suggested_places admin read" on public.suggested_places;
create policy "suggested_places admin read" on public.suggested_places
  for select to authenticated using (public.nx_is_admin_user());
drop policy if exists "suggested_places admin update" on public.suggested_places;
create policy "suggested_places admin update" on public.suggested_places
  for update to authenticated using (public.nx_is_admin_user()) with check (public.nx_is_admin_user());
revoke insert, delete on public.suggested_places from anon, authenticated;
grant select, update on public.suggested_places to authenticated;
grant all on public.suggested_places to service_role;

-- Edge Function: insert a place, or add 1 to times_seen if it is known.
create or replace function public.nx_suggest_place(
  p_place_id text, p_name text, p_address text, p_lat double precision, p_lng double precision)
returns void
language sql security definer set search_path = public
as $$
  insert into suggested_places (google_place_id, name, address, lat, lng)
  values (p_place_id, p_name, p_address, p_lat, p_lng)
  on conflict (google_place_id) do update
    set times_seen = suggested_places.times_seen + 1,
        name = excluded.name,
        address = coalesce(excluded.address, suggested_places.address);
$$;
revoke all on function public.nx_suggest_place(text, text, text, double precision, double precision)
  from public, anon, authenticated;
grant execute on function public.nx_suggest_place(text, text, text, double precision, double precision)
  to service_role;

-- Admin: Add to Places / Ignore.
create or replace function public.admin_set_suggested_place(p_id uuid, p_status text)
returns void
language plpgsql security definer set search_path = public
as $$
declare v_name text;
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Admins only.', hint = 'nexride_user';
  end if;
  if p_status not in ('added', 'ignored', 'pending') then
    raise exception using message = 'Unknown status.', hint = 'nexride_user';
  end if;
  update suggested_places set status = p_status where id = p_id returning name into v_name;
  perform log_activity('place',
    case p_status when 'added' then 'Added suggested place: ' when 'ignored' then 'Ignored suggested place: '
                  else 'Suggested place back to pending: ' end || coalesce(v_name, '-'),
    'suggested_place', p_id::text, jsonb_build_object('status', p_status));
end $$;
revoke all on function public.admin_set_suggested_place(uuid, text) from public, anon;
grant execute on function public.admin_set_suggested_place(uuid, text) to authenticated;

-- ===========================================================================
-- 3. rides: seats offered + Google route
-- ===========================================================================
alter table public.rides add column if not exists seats_offered int not null default 4;
alter table public.rides add column if not exists route_distance_m int;
alter table public.rides add column if not exists route_duration_s int;
alter table public.rides add column if not exists route_polyline text;

-- Older rides: seats offered = free seats + confirmed Passengers (1-4).
update public.rides r
set seats_offered = least(4, greatest(1,
      coalesce(r.available_seats, 0) +
      (select count(*) from public.bookings b
       where b.ride_id = r.id and b.status::text in ('accepted', 'completed'))::int))
where r.route_distance_m is null;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'rides_seats_offered_check') then
    alter table public.rides add constraint rides_seats_offered_check
      check (seats_offered between 1 and 4);
  end if;
end $$;

-- A booking (new, or becoming accepted) is refused when the ride is full.
create or replace function public._nx_bookings_seat_limit()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_offered int;
  v_taken int;
begin
  if new.status::text not in ('pending', 'accepted') then
    return new;
  end if;
  if tg_op = 'UPDATE' and old.status::text = new.status::text then
    return new;
  end if;
  select seats_offered into v_offered from rides where id = new.ride_id for update;
  select count(*) into v_taken from bookings b
  where b.ride_id = new.ride_id and b.status::text = 'accepted' and b.id <> new.id;
  if v_offered is not null and v_taken >= v_offered then
    raise exception using message = 'This Ride Is Full', hint = 'nexride_user';
  end if;
  return new;
end $$;

drop trigger if exists nx_bookings_seat_limit on public.bookings;
create trigger nx_bookings_seat_limit
  before insert or update of status on public.bookings
  for each row execute function public._nx_bookings_seat_limit();

-- Join Request check: same message when the ride is full.
create or replace function public.nx_ride_full(p_ride uuid)
returns boolean
language sql stable security definer set search_path = public
as $$
  select coalesce((select count(*) from bookings b
                   where b.ride_id = p_ride and b.status::text = 'accepted')
                  >= (select seats_offered from rides where id = p_ride), false);
$$;
revoke all on function public.nx_ride_full(uuid) from public, anon;
grant execute on function public.nx_ride_full(uuid) to authenticated;

notify pgrst, 'reload schema';
