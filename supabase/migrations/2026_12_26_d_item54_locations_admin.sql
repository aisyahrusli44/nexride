-- ===========================================================================
-- Item 54 · File D · Locations (one source of truth + search), Best Match
-- counts, Activity Log filters + KPIs, Announcement groups.
-- Run AFTER File C.  Safe to run again.
--
-- Locations stay in the table admin and app already share:
--   public.campus_locations  (no second table, no copy to keep in step).
-- New columns:  campus_locations.is_active, campus_locations.updated_at
--               (+ campus_locations.aliases text[] only if it is missing)
-- ===========================================================================


-- ===========================================================================
-- 1. Locations: one table for admin and app
-- ===========================================================================
alter table public.campus_locations add column if not exists aliases text[];
alter table public.campus_locations add column if not exists is_active boolean not null default true;
alter table public.campus_locations add column if not exists updated_at timestamptz not null default now();

-- Tidy name / code on every save, stamp updated_at.
create or replace function public._nx_locations_tidy()
returns trigger
language plpgsql
as $$
begin
  new.location_name := regexp_replace(btrim(coalesce(new.location_name, '')), '\s+', ' ', 'g');
  new.location_code := nullif(upper(regexp_replace(coalesce(new.location_code, ''), '\s+', '', 'g')), '');
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists nx_locations_tidy on public.campus_locations;
create trigger nx_locations_tidy
  before insert or update on public.campus_locations
  for each row execute function public._nx_locations_tidy();

-- RLS: students see active places with a pin; only admins change places.
alter table public.campus_locations enable row level security;
do $$
declare p record;
begin
  for p in select policyname from pg_policies
           where schemaname = 'public' and tablename = 'campus_locations'
  loop
    execute format('drop policy if exists %I on public.campus_locations', p.policyname);
  end loop;
end $$;

create policy "locations: read active with pin" on public.campus_locations
  for select to authenticated
  using (public.nx_is_admin_user()
         or (is_active and latitude is not null and longitude is not null));
create policy "locations: admins insert" on public.campus_locations
  for insert to authenticated with check (public.nx_is_admin_user());
create policy "locations: admins update" on public.campus_locations
  for update to authenticated using (public.nx_is_admin_user()) with check (public.nx_is_admin_user());
create policy "locations: admins delete" on public.campus_locations
  for delete to authenticated using (public.nx_is_admin_user());

-- Realtime: the app reloads places when an admin saves one.
do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public'
                   and tablename = 'campus_locations') then
    alter publication supabase_realtime add table public.campus_locations;
  end if;
exception when others then
  raise notice 'Realtime for campus_locations: %', sqlerrm;
end $$;

-- Case and accent folding ("Café" = "cafe", "Za'ba" = "zaba").
do $$
begin
  create extension if not exists unaccent with schema extensions;
exception when others then
  raise notice 'unaccent not available: %', sqlerrm;
end $$;

do $$
declare v_schema text;
begin
  select n.nspname into v_schema
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where p.proname = 'unaccent' and pg_get_function_identity_arguments(p.oid) = 'text'
  limit 1;
  if v_schema is not null then
    execute format($f$
      create or replace function public.nx_fold(p text) returns text
      language sql stable set search_path = public
      as $b$ select regexp_replace(lower(%I.unaccent(btrim(coalesce(p, '')))), '[''’‘`´]', '', 'g') $b$
    $f$, v_schema);
  else
    create or replace function public.nx_fold(p text) returns text
    language sql immutable
    as $b$ select regexp_replace(lower(btrim(coalesce(p, ''))), '[''’‘`´]', '', 'g') $b$;
  end if;
end $$;
grant execute on function public.nx_fold(text) to authenticated;

-- Search every place picker uses: name, Short Code or any Also Known As.
-- Order: exact Short Code, name starts with, Busy Places (last 30 days), name.
drop function if exists public.search_locations(text);
create function public.search_locations(q text)
returns table (
  id            text,
  campus        text,
  area          text,
  location_name text,
  location_code text,
  aliases       text[],
  latitude      double precision,
  longitude     double precision,
  busy          integer
)
language plpgsql stable security definer set search_path = public
as $$
#variable_conflict use_column
declare
  v_q text := nx_fold(q);
begin
  return query
  with places as (
    select c.id::text as pid,
           upper(btrim(c.campus::text)) as camp,
           c.location_name as pname,
           c.location_code as pcode,
           coalesce(c.aliases, '{}'::text[]) as paka,
           c.latitude::double precision as plat,
           c.longitude::double precision as plng
    from campus_locations c
    where nx_is_admin_user()
       or (coalesce(c.is_active, true) and c.latitude is not null and c.longitude is not null)
  ),
  hits as (
    select p.*,
           (nx_fold(p.pcode) = v_q) as code_exact,
           (nx_fold(p.pname) like v_q || '%') as name_starts
    from places p
    where v_q = ''
       or nx_fold(p.pname) like '%' || v_q || '%'
       or nx_fold(p.pcode) like '%' || v_q || '%'
       or exists (select 1 from unnest(p.paka) a where nx_fold(a) like '%' || v_q || '%')
       or replace(nx_fold(p.pname), ' ', '') like '%' || replace(v_q, ' ', '') || '%'
  ),
  busy as (
    select x.pid, count(*)::int as n from (
      select rr.pickup_location_id::text as pid from ride_requests rr
      where rr.created_at > now() - interval '30 days'
      union all
      select r.pickup_location_id::text from rides r
      where r.created_at > now() - interval '30 days'
    ) x group by x.pid
  )
  select h.pid,
         case when h.camp in ('KSAS', 'KSAJS') then h.camp else 'OTHER' end,
         case when h.camp in ('KSAS', 'KSAJS') then h.camp else 'Town' end,
         h.pname, h.pcode, h.paka, h.plat, h.plng,
         coalesce(b.n, 0)
  from hits h left join busy b on b.pid = h.pid
  order by h.code_exact desc, h.name_starts desc, coalesce(b.n, 0) desc, h.pname
  limit 60;
end $$;
revoke all on function public.search_locations(text) from public, anon;
grant execute on function public.search_locations(text) to authenticated;


-- ===========================================================================
-- 2. Available Rides · Best Match: Female Passengers already on each ride
--    (counts only, no names).
-- ===========================================================================
create or replace function public.ride_female_counts(p_rides uuid[])
returns table (ride_id uuid, female_passengers integer)
language sql stable security definer set search_path = public
as $$
  select r.id,
         (select count(*)::int from bookings b
          where b.ride_id = r.id and b.status::text = 'accepted'
            and nx_gender_of(b.passenger_id) = 'female')
  from rides r
  where r.id = any (coalesce(p_rides, '{}'::uuid[]))
$$;
revoke all on function public.ride_female_counts(uuid[]) from public, anon;
grant execute on function public.ride_female_counts(uuid[]) to authenticated;


-- ===========================================================================
-- 3. Activity Log: date range + Safety / Penalties chips + KPI cards
--    p_types may hold the real types plus two groups:
--      'safety'  = SOS, Not This Car, Gender Safety Rule, Driver No-show
--      'penalty' = warnings, suspensions, bans and lifts (manual + automatic)
-- ===========================================================================
create or replace function public.nx_log_is_safety(p_type text, p_action text)
returns boolean
language sql immutable
as $$
  select p_type in ('safety', 'sos')
      or p_action ilike 'Not This Car%'
      or p_action ilike 'Gender Safety Rule%'
      or p_action ilike 'Reported Driver No-show%'
      or p_action ilike '%SOS%'
$$;

create or replace function public.nx_log_is_penalty(p_type text, p_details jsonb)
returns boolean
language sql immutable
as $$
  select p_type = 'account' and coalesce(p_details, '{}'::jsonb) ? 'kind'
         and (p_details ->> 'kind') in ('warning', 'suspension', 'ban', 'lift')
$$;

drop function if exists public.admin_activity_log(text[], text, int, int);
drop function if exists public.admin_activity_log(text[], text, int, int, timestamptz);
create function public.admin_activity_log(
  p_types  text[]      default null,
  p_search text        default null,
  p_limit  int         default 25,
  p_offset int         default 0,
  p_since  timestamptz default null
)
returns table (
  id           bigint,
  created_at   timestamptz,
  actor_id     uuid,
  actor_name   text,
  actor_role   text,
  type         text,
  action       text,
  target_type  text,
  target_id    text,
  details      jsonb,
  total_count  bigint
)
language plpgsql stable security definer set search_path = public
as $$
#variable_conflict use_column
declare
  v_q text := nullif(btrim(coalesce(p_search, '')), '');
  v_all boolean := p_types is null or cardinality(p_types) = 0;
begin
  if not public.nx_is_admin_user() then
    raise exception 'Admins only.' using hint = 'nexride_user';
  end if;

  return query
  with base as (
    select l.*,
           case when l.actor_id is null then 'System'
                else coalesce(nullif(btrim(p.full_name), ''), 'Unknown user') end as who
    from public.activity_log l
    left join public.profiles p on p.id = l.actor_id
    where p_since is null or l.created_at >= p_since
  ),
  hits as (
    select r.* from base r
    where (v_all
           or r.type = any (p_types)
           or ('safety' = any (p_types) and nx_log_is_safety(r.type, r.action))
           or ('penalty' = any (p_types) and nx_log_is_penalty(r.type, r.details)))
      and (v_q is null
           or r.who ilike '%' || v_q || '%'
           or r.action ilike '%' || v_q || '%'
           or r.id::text = v_q
           or coalesce(r.target_id, '') ilike '%' || v_q || '%'
           or coalesce(r.details::text, '') ilike '%' || v_q || '%')
  )
  select h.id, h.created_at, h.actor_id, h.who, h.actor_role, h.type, h.action,
         h.target_type, h.target_id, h.details,
         count(*) over ()::bigint
  from hits h
  order by h.created_at desc, h.id desc
  limit greatest(1, least(coalesce(p_limit, 25), 5000))
  offset greatest(0, coalesce(p_offset, 0));
end $$;
revoke all on function public.admin_activity_log(text[], text, int, int, timestamptz) from public, anon;
grant execute on function public.admin_activity_log(text[], text, int, int, timestamptz) to authenticated;

-- 4 KPI cards: Records Today, Admin Actions, Automatic Actions, Penalties this week.
create or replace function public.admin_activity_kpis()
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  v_today timestamptz := date_trunc('day', now() at time zone 'Asia/Kuala_Lumpur') at time zone 'Asia/Kuala_Lumpur';
  v_week  timestamptz := date_trunc('week', now() at time zone 'Asia/Kuala_Lumpur') at time zone 'Asia/Kuala_Lumpur';
begin
  if not public.nx_is_admin_user() then
    raise exception 'Admins only.' using hint = 'nexride_user';
  end if;
  return jsonb_build_object(
    'today',     (select count(*) from activity_log where created_at >= v_today),
    'admin',     (select count(*) from activity_log where created_at >= v_today and actor_role = 'admin'),
    'automatic', (select count(*) from activity_log where created_at >= v_today and actor_role = 'system'),
    'penalties', (select count(*) from activity_log where created_at >= v_week and nx_log_is_penalty(type, details)));
end $$;
revoke all on function public.admin_activity_kpis() from public, anon;
grant execute on function public.admin_activity_kpis() to authenticated;


-- ===========================================================================
-- 4. Announcement: send to All Students / Passengers / Verified Drivers
--    One notifications row per user (the existing trigger pushes it to the
--    phone), plus an Activity Log entry.
--    Passengers = students who are not Verified Drivers.
-- ===========================================================================
create or replace function public.nx_announce_ids(p_audience text)
returns setof uuid
language sql stable security definer set search_path = public
as $$
  select p.id from profiles p
  where coalesce(p.role::text, '') <> 'admin'
    and case lower(coalesce(p_audience, 'all'))
          when 'pax' then not coalesce(p.is_verified_driver, false)
          when 'drv' then coalesce(p.is_verified_driver, false)
          else true end
$$;
revoke all on function public.nx_announce_ids(text) from public, anon, authenticated;

create or replace function public.admin_announce_counts()
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  if not public.nx_is_admin_user() then
    raise exception 'Admins only.' using hint = 'nexride_user';
  end if;
  return jsonb_build_object(
    'all', (select count(*) from nx_announce_ids('all')),
    'pax', (select count(*) from nx_announce_ids('pax')),
    'drv', (select count(*) from nx_announce_ids('drv')));
end $$;
revoke all on function public.admin_announce_counts() from public, anon;
grant execute on function public.admin_announce_counts() to authenticated;

create or replace function public.admin_announce_to(p_title text, p_message text, p_audience text)
returns integer
language plpgsql security definer set search_path = public
as $$
declare
  v_title text := left(btrim(coalesce(p_title, '')), 60);
  v_msg   text := left(btrim(coalesce(p_message, '')), 300);
  v_aud   text := case lower(coalesce(p_audience, 'all')) when 'pax' then 'pax' when 'drv' then 'drv' else 'all' end;
  v_label text;
  v_n     int := 0;
  u       uuid;
begin
  if not public.nx_is_admin_user() then
    raise exception using message = 'Admins only.', hint = 'nexride_user';
  end if;
  if v_title = '' or v_msg = '' then
    raise exception using message = 'Write a Title and a Message first.', hint = 'nexride_user';
  end if;
  v_label := case v_aud when 'pax' then 'Passengers' when 'drv' then 'Verified Drivers' else 'All Students' end;
  for u in select * from nx_announce_ids(v_aud) loop
    perform nx_notify(u, v_title, v_msg, 'announcement', null);
    v_n := v_n + 1;
  end loop;
  perform log_activity('account',
    'Sent announcement "' || v_title || '" to ' || v_n || ' ' || v_label,
    'announcement', null,
    jsonb_build_object('title', v_title, 'message', v_msg, 'audience', v_aud, 'sent_to', v_n));
  return v_n;
end $$;
revoke all on function public.admin_announce_to(text, text, text) from public, anon;
grant execute on function public.admin_announce_to(text, text, text) to authenticated;


-- ===========================================================================
-- Test (Part 13):
--   select * from public.search_locations('khas');   -- must return Cafe KHAR
--   (as an admin, or a student when Cafe KHAR is shown in the app and has a pin)
-- Check one place directly:
--   select id, location_name, location_code, aliases, is_active, latitude, longitude
--   from public.campus_locations where location_name ilike '%khar%';
-- ===========================================================================

notify pgrst, 'reload schema';
