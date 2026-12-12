-- NexRide: caches for Google Routes + Google Weather.
-- Run once in Supabase Dashboard -> SQL Editor.
--
-- Only the Edge Function "google-proxy" writes these tables (it uses the
-- service-role key, which skips RLS). Signed-in users can only read them.

-- ---------------------------------------------------------------- routes
-- One row per (pickup place, destination place). The place coordinates are
-- saved too: if an admin moves a pin, the row no longer matches and the
-- route is fetched again once.
create table if not exists public.route_cache (
  -- campus_locations.id as text (works whether the id is uuid or a number)
  from_location_id text not null,
  to_location_id   text not null,
  from_lat double precision not null,
  from_lng double precision not null,
  to_lat   double precision not null,
  to_lng   double precision not null,
  distance_m integer not null,
  duration_s integer not null,
  polyline   text,
  updated_at timestamptz not null default now(),
  primary key (from_location_id, to_location_id)
);

alter table public.route_cache enable row level security;

drop policy if exists "route_cache read" on public.route_cache;
create policy "route_cache read" on public.route_cache
  for select to authenticated using (true);

-- ---------------------------------------------------------------- weather
-- One shared row for Tanjong Malim (KSAS and KSAJS are close together).
-- Refreshed by the Edge Function at most every 30 minutes.
create table if not exists public.weather_cache (
  id text primary key,                 -- 'tanjong_malim'
  data jsonb not null,
  fetched_at timestamptz not null default now()
);

alter table public.weather_cache enable row level security;

drop policy if exists "weather_cache read" on public.weather_cache;
create policy "weather_cache read" on public.weather_cache
  for select to authenticated using (true);

-- Signed-in users may read (this project does not grant tables by default).
grant select on public.route_cache to authenticated;
grant select on public.weather_cache to authenticated;
grant all on public.route_cache to service_role;
grant all on public.weather_cache to service_role;

-- No insert / update / delete policies on purpose: the app cannot write.
