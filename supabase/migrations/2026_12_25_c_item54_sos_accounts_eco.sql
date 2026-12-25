-- ===========================================================================
-- Item 54 · File C · SOS data, Matric No., Terms v1.1, Driver documents
-- expiry, Eco Points v2, admin Ride History, cron.  Run after File B.
-- Safe to run again.
--
-- New columns: sos_alerts.admin_details, profiles.matric_no,
--   profiles.driver_pause_reason, driver_verifications.road_tax_expiry,
--   driver_verifications.licence_reminded_at / road_tax_reminded_at,
--   rides.gps_km, rides.eco_flag, app_settings.trip_checks_enabled
-- ===========================================================================


-- ===========================================================================
-- 1. SOS: what is sent. Phone numbers go to NexRide Admin only.
-- ===========================================================================
alter table public.sos_alerts add column if not exists admin_details jsonb;

-- Summary without phone numbers (SMS + the app banner).
create or replace function public.nx_sos_summary(p_sos uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  s sos_alerts%rowtype;
  v jsonb := '{}'::jsonb;
begin
  select * into s from sos_alerts where id = p_sos;
  if not found then return v; end if;
  v := jsonb_build_object(
    'name', (select full_name from profiles where id = s.user_id),
    'pressed_at', ltrim(to_char(s.created_at at time zone 'Asia/Kuala_Lumpur', 'HH12:MI AM, DD Mon'), '0'),
    'pressed_location', case when s.lat is not null
                             then 'https://maps.google.com/?q=' || s.lat || ',' || s.lng end,
    'last_location', case when coalesce(s.live_lat, s.lat) is not null
                          then 'https://maps.google.com/?q=' || coalesce(s.live_lat, s.lat) || ',' || coalesce(s.live_lng, s.lng) end,
    'live_link', case when s.share_token is not null
                      then 'https://nexride-admin.web.app/sos/' || s.share_token end);
  if s.ride_id is not null then
    select v || jsonb_build_object(
             'driver', d.full_name,
             'car', btrim(coalesce(initcap(vh.color), '') || ' ' || coalesce(initcap(vh.vehicle_model), '')),
             'plate', upper(coalesce(vh.registration_number, '')),
             'ride_code', upper(left(r.id::text, 8)),
             'route', coalesce(r.pickup_location, '') || ' → ' || coalesce(r.destination, ''))
    into v
    from rides r
    left join profiles d on d.id = r.driver_id
    left join vehicles vh on vh.id = r.vehicle_id
    where r.id = s.ride_id;
  end if;
  return v;
end $$;
revoke all on function public.nx_sos_summary(uuid) from public, anon, authenticated;

-- SMS text for the Emergency Contact: no Driver phone, no student phone.
create or replace function public.nx_sos_message(p_sos uuid)
returns text
language plpgsql stable security definer set search_path = public
as $$
declare m jsonb := nx_sos_summary(p_sos);
begin
  return 'NEXRIDE SOS: ' || coalesce(m->>'name', 'A NexRide student') || ' needs help. '
         || 'SOS pressed ' || coalesce(m->>'pressed_at', '') || '. '
         || case when m ? 'pressed_location' and m->>'pressed_location' is not null
                 then 'Location when pressed: ' || (m->>'pressed_location') || ' ' else '' end
         || case when m->>'live_link' is not null then 'Live Location: ' || (m->>'live_link') || ' ' else '' end
         || case when m->>'last_location' is not null then 'Last Known Location: ' || (m->>'last_location') || ' ' else '' end
         || case when m->>'ride_code' is not null
                 then 'Driver ' || coalesce(m->>'driver', '-') || ', ' || coalesce(m->>'car', '-') || ' · '
                      || coalesce(m->>'plate', '-') || '. Ride ' || (m->>'ride_code') || ' (' || coalesce(m->>'route', '') || ').'
                 else '' end;
end $$;
revoke all on function public.nx_sos_message(uuid) from public, anon, authenticated;

-- Admin copy: the summary + phone numbers (student and Driver).
create or replace function public._nx_sos_admin_details()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  new.admin_details := nx_sos_summary(new.id) || jsonb_build_object(
    'student_phone', (select phone from profiles where id = new.user_id),
    'driver_phone', (select p.phone from rides r join profiles p on p.id = r.driver_id where r.id = new.ride_id),
    'ride_id', new.ride_id);
  return new;
exception when others then
  return new;
end $$;

drop trigger if exists nx_sos_admin_details on public.sos_alerts;
create trigger nx_sos_admin_details
  before update of message, live_lat on public.sos_alerts
  for each row execute function public._nx_sos_admin_details();

-- start_sos: same as Part 5 (item 52), now also returns the summary.
create or replace function public.start_sos(
  p_ride uuid default null, p_lat double precision default null, p_lng double precision default null
)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_id    uuid;
  v_token text;
  c       record;
  v_msg   text;
begin
  if auth.uid() is null then
    raise exception using message = 'Please sign in again.', hint = 'nexride_user';
  end if;

  select id, share_token into v_id, v_token from sos_alerts
  where user_id = auth.uid() and coalesce(status, 'active') = 'active'
    and created_at > now() - interval '6 hours'
  order by created_at desc limit 1;

  if v_id is null then
    v_token := replace(gen_random_uuid()::text, '-', '');
    insert into sos_alerts (user_id, ride_id, lat, lng, live_lat, live_lng, live_at, share_token)
    values (auth.uid(), p_ride, p_lat, p_lng, p_lat, p_lng, case when p_lat is not null then now() end, v_token)
    returning id into v_id;
  else
    if v_token is null then
      v_token := replace(gen_random_uuid()::text, '-', '');
      update sos_alerts set share_token = v_token where id = v_id;
    end if;
    if p_lat is not null then
      update sos_alerts set live_lat = p_lat, live_lng = p_lng, live_at = now() where id = v_id;
    end if;
  end if;

  v_msg := nx_sos_message(v_id);
  update sos_alerts set message = v_msg where id = v_id;

  select coalesce(e.name, p.emergency_contact_name) as name,
         coalesce(e.relationship, '') as relationship,
         coalesce(e.phone, p.emergency_contact_phone) as phone
  into c
  from profiles p left join emergency_contacts e on e.user_id = p.id
  where p.id = auth.uid();

  insert into sos_deliveries (sos_id, channel, status, detail)
  values (v_id, 'admin', 'sent', 'NexRide Admin notified in the web console');

  begin
    perform log_activity('sos', 'SOS alert started', 'sos_alert', v_id::text,
                         jsonb_build_object('ride_id', p_ride, 'channel', 'sms'));
  exception when others then null;
  end;

  return jsonb_build_object(
    'id', v_id, 'token', v_token,
    'link', 'https://nexride-admin.web.app/sos/' || v_token,
    'message', v_msg,
    'summary', nx_sos_summary(v_id),
    'contact', jsonb_build_object('name', c.name, 'relationship', c.relationship,
                                  'phone', c.phone));
end $$;

revoke all on function public.start_sos(uuid, double precision, double precision) from public, anon;
grant execute on function public.start_sos(uuid, double precision, double precision) to authenticated;


-- ===========================================================================
-- 2. Matric No.: one account per Matric No., must match the UPSI email.
-- ===========================================================================
alter table public.profiles add column if not exists matric_no text;
create unique index if not exists profiles_matric_no_key
  on public.profiles (upper(btrim(matric_no))) where matric_no is not null and btrim(matric_no) <> '';

create or replace function public.matric_taken(p_matric text)
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (select 1 from profiles
                 where upper(btrim(matric_no)) = upper(regexp_replace(coalesce(p_matric, ''), '\s', '', 'g'))
                   and id is distinct from auth.uid())
$$;
revoke all on function public.matric_taken(text) from public;
grant execute on function public.matric_taken(text) to anon, authenticated;

create or replace function public.set_my_matric(p_matric text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_m     text := upper(regexp_replace(coalesce(p_matric, ''), '\s', '', 'g'));
  v_email text;
  v_from  text;
begin
  if auth.uid() is null then
    raise exception using message = 'Please sign in again.', hint = 'nexride_user';
  end if;
  if v_m !~ '^[A-Z][0-9]{6,12}$' then
    raise exception using message = 'Enter a valid Matric No., e.g. D20231077777.', hint = 'nexride_user';
  end if;
  select email into v_email from auth.users where id = auth.uid();
  v_from := upper(split_part(coalesce(v_email, ''), '@', 1));
  if v_from <> v_m then
    raise exception using message = 'The Matric No. must match your UPSI email (' || v_from || ').', hint = 'nexride_user';
  end if;
  if exists (select 1 from profiles where upper(btrim(matric_no)) = v_m and id <> auth.uid()) then
    raise exception using message = 'This Matric No. already has an account.', hint = 'nexride_user';
  end if;
  if exists (select 1 from profiles where id = auth.uid() and btrim(coalesce(matric_no, '')) <> ''
             and upper(btrim(matric_no)) <> v_m) and not nx_is_admin_user() then
    raise exception using message = 'Your Matric No. is already saved. Ask NexRide Admin to change it.', hint = 'nexride_user';
  end if;
  update profiles set matric_no = v_m where id = auth.uid();
  perform log_activity('account', 'Saved Matric No. ' || v_m, 'profile', auth.uid()::text, null, 'passenger');
  return jsonb_build_object('matric_no', v_m);
end $$;
revoke all on function public.set_my_matric(text) from public, anon;
grant execute on function public.set_my_matric(text) to authenticated;


-- ===========================================================================
-- 3. Terms & Conditions v1.1 (7 ticks). Everyone accepts v1.1 once.
-- ===========================================================================
update public.app_settings set terms_version = '1.1'
where coalesce(nullif(btrim(terms_version), ''), '1.0') = '1.0';


-- ===========================================================================
-- 4. Driver documents expiry
-- ===========================================================================
alter table public.driver_verifications add column if not exists road_tax_expiry date;
alter table public.driver_verifications add column if not exists licence_reminded_at timestamptz;
alter table public.driver_verifications add column if not exists road_tax_reminded_at timestamptz;
alter table public.profiles add column if not exists driver_pause_reason text;

-- Approval clears the pause.
create or replace function public._nx_profiles_unpause()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if coalesce(new.is_verified_driver, false) and not coalesce(old.is_verified_driver, false) then
    new.driver_pause_reason := null;
  end if;
  return new;
end $$;
drop trigger if exists nx_profiles_unpause on public.profiles;
create trigger nx_profiles_unpause
  before update of is_verified_driver on public.profiles
  for each row execute function public._nx_profiles_unpause();

-- Paused drivers can't offer rides.
create or replace function public._nx_rides_paused_check()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if exists (select 1 from profiles where id = new.driver_id and driver_pause_reason is not null) then
    raise exception using
      message = 'Paused (Document Expired). Upload new documents in Driver Verification to offer rides again.',
      hint = 'nexride_user';
  end if;
  return new;
end $$;
drop trigger if exists nx_rides_paused_check on public.rides;
create trigger nx_rides_paused_check
  before insert on public.rides
  for each row execute function public._nx_rides_paused_check();

-- Daily: reminders 30 days before, pause on the expiry date.
create or replace function public.nx_doc_expiry_tick()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v record;
  v_today date := (now() at time zone 'Asia/Kuala_Lumpur')::date;
  v_rem int := 0;
  v_paused int := 0;
begin
  for v in
    select distinct on (dv.user_id) dv.*
    from driver_verifications dv
    join profiles p on p.id = dv.user_id
    where dv.status::text = 'approved' and coalesce(p.is_verified_driver, false)
    order by dv.user_id, dv.created_at desc
  loop
    -- Expired → Paused (Document Expired).
    if (v.licence_expiry is not null and v.licence_expiry <= v_today)
       or (v.road_tax_expiry is not null and v.road_tax_expiry <= v_today) then
      update profiles set is_verified_driver = false, driver_pause_reason = 'document_expired'
      where id = v.user_id;
      v_paused := v_paused + 1;
      begin
        perform nx_notify(v.user_id, 'Driving Paused (Document Expired)',
          'Your ' || case when v.licence_expiry <= v_today then 'Driving Licence' else 'Road Tax' end
          || ' expired today. Upload new documents in Driver Verification. You can offer rides again after NexRide Admin approves them.',
          'doc_expiry', null);
        perform nx_push(array[v.user_id], 'Driving Paused (Document Expired)',
          'Upload new documents to offer rides again.', 'doc_expiry', 'account', 'activity', null, false, 'android');
        perform log_activity('driver', 'Driver Paused (Document Expired)', 'profile', v.user_id::text,
          jsonb_build_object('licence_expiry', v.licence_expiry, 'road_tax_expiry', v.road_tax_expiry), 'system');
      exception when others then null;
      end;
      continue;
    end if;
    -- 30 days before: one reminder per document.
    if v.licence_expiry is not null and v.licence_expiry <= v_today + 30 and v.licence_reminded_at is null then
      update driver_verifications set licence_reminded_at = now() where id = v.id;
      v_rem := v_rem + 1;
      begin
        perform nx_notify(v.user_id, 'Licence Expires Soon',
          'Your Driving Licence expires on ' || to_char(v.licence_expiry, 'FMDD Mon YYYY')
          || '. Renew it and upload the new one so you can keep driving.', 'doc_expiry', null);
        perform nx_push(array[v.user_id], 'Licence Expires Soon',
          'Your Driving Licence expires on ' || to_char(v.licence_expiry, 'FMDD Mon YYYY') || '.',
          'doc_expiry', 'account', 'activity', null, false, 'android');
      exception when others then null;
      end;
    end if;
    if v.road_tax_expiry is not null and v.road_tax_expiry <= v_today + 30 and v.road_tax_reminded_at is null then
      update driver_verifications set road_tax_reminded_at = now() where id = v.id;
      v_rem := v_rem + 1;
      begin
        perform nx_notify(v.user_id, 'Road Tax Expires Soon',
          'Your Road Tax expires on ' || to_char(v.road_tax_expiry, 'FMDD Mon YYYY')
          || '. Renew it and upload the new one so you can keep driving.', 'doc_expiry', null);
        perform nx_push(array[v.user_id], 'Road Tax Expires Soon',
          'Your Road Tax expires on ' || to_char(v.road_tax_expiry, 'FMDD Mon YYYY') || '.',
          'doc_expiry', 'account', 'activity', null, false, 'android');
      exception when others then null;
      end;
    end if;
  end loop;
  return jsonb_build_object('reminders', v_rem, 'paused', v_paused);
end $$;
revoke all on function public.nx_doc_expiry_tick() from public, anon, authenticated;

-- Daily pg_cron job at 9:00 AM Malaysia time (01:00 UTC).
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'nexride-doc-expiry';
    perform cron.schedule('nexride-doc-expiry', '0 1 * * *', 'select public.nx_doc_expiry_tick()');
  else
    raise notice 'pg_cron is not enabled: run select public.nx_doc_expiry_tick(); daily.';
  end if;
end $$;


-- ===========================================================================
-- 5. Eco Points v2
--    * Upheld report (Warn / Suspend): −25 Eco Points for 30 days.
--    * trip_checks_enabled (hidden, default false):
--        GPS Verified: the Driver's GPS covered ≥ 70% of the route KM.
--        Fair Points: one Passenger gives a Driver points for max 1 trip a day.
-- ===========================================================================
alter table public.app_settings add column if not exists trip_checks_enabled boolean not null default false;
alter table public.rides add column if not exists gps_km numeric(8,2) not null default 0;
alter table public.rides add column if not exists eco_flag text;

create or replace function public.nx_trip_checks()
returns boolean
language sql stable security definer set search_path = public
as $$ select coalesce((select trip_checks_enabled from app_settings limit 1), false) $$;
grant execute on function public.nx_trip_checks() to authenticated;

-- GPS KM driven while the trip is "started" (from the 5 s location updates).
create or replace function public._nx_ride_locations_km()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  d  double precision;
  dt double precision;
begin
  if old.lat is null or new.lat is null then return new; end if;
  if not exists (select 1 from rides where id = new.ride_id and trip_status = 'started') then
    return new;
  end if;
  d := 2 * 6371000 * asin(sqrt(
         power(sin(radians(new.lat - old.lat) / 2), 2)
         + cos(radians(old.lat)) * cos(radians(new.lat)) * power(sin(radians(new.lng - old.lng) / 2), 2)));
  dt := greatest(extract(epoch from (coalesce(new.updated_at, now()) - coalesce(old.updated_at, now() - interval '5 seconds'))), 1);
  if d > 2 and d / dt <= 42 then   -- ignore jitter and jumps over ~150 km/h
    update rides set gps_km = coalesce(gps_km, 0) + round((d / 1000)::numeric, 3) where id = new.ride_id;
  end if;
  return new;
exception when others then
  return new;
end $$;
drop trigger if exists nx_ride_locations_km on public.ride_locations;
create trigger nx_ride_locations_km
  before update on public.ride_locations
  for each row execute function public._nx_ride_locations_km();

-- GPS check for one ride (Trip Done · Driver).
create or replace function public.ride_gps_check(p_ride uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare r rides%rowtype; v_pct numeric;
begin
  select * into r from rides where id = p_ride;
  if not found then return null; end if;
  v_pct := case when coalesce(r.distance_km, 0) > 0
                then round(least(coalesce(r.gps_km, 0) / r.distance_km * 100, 100)) else 100 end;
  return jsonb_build_object('enabled', nx_trip_checks(), 'gps_km', round(coalesce(r.gps_km, 0), 1),
                            'route_km', round(coalesce(r.distance_km, 0), 1), 'pct', v_pct, 'ok', v_pct >= 70);
end $$;
revoke all on function public.ride_gps_check(uuid) from public, anon;
grant execute on function public.ride_gps_check(uuid) to authenticated;

-- Admin flag when a completed trip fails the GPS check.
create or replace function public._nx_rides_gps_flag()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if new.trip_status = 'completed' and old.trip_status is distinct from 'completed'
     and nx_trip_checks() and coalesce(new.distance_km, 0) > 0
     and coalesce(new.gps_km, 0) < 0.7 * new.distance_km then
    new.eco_flag := 'gps_short';
    begin
      insert into admin_notifications (type, title, body, link, urgent)
      values ('report', 'GPS Check Failed',
              coalesce(new.pickup_location, '') || ' → ' || coalesce(new.destination, '') || ' · '
              || round(coalesce(new.gps_km, 0), 1) || ' of ' || round(new.distance_km, 1) || ' KM driven. 0 Eco Points.',
              '/users/' || new.driver_id, false);
      perform log_activity('trip', 'GPS check failed (0 Eco Points)', 'ride', new.id::text,
        jsonb_build_object('gps_km', new.gps_km, 'route_km', new.distance_km), 'system');
    exception when others then null;
    end;
  end if;
  return new;
end $$;
drop trigger if exists nx_rides_gps_flag on public.rides;
create trigger nx_rides_gps_flag
  before update of trip_status on public.rides
  for each row execute function public._nx_rides_gps_flag();

-- Raw points with the trip checks (same columns as item 39).
create or replace function public.driver_eco_stats_raw(p_driver uuid)
returns table (
  points_30d numeric, level text, next_level text, points_to_next numeric,
  expiring_points numeric, expiring_in_days integer, level_after_expiry text,
  lifetime_km_saved numeric, seats_shared integer
)
language plpgsql stable security definer set search_path = public
as $$
declare
  v_now   timestamptz := now();
  v_chk   boolean := nx_trip_checks();
  v_pts numeric; v_exp numeric; v_first timestamptz; v_life numeric; v_seats integer;
  v_level text; v_next text;
begin
  with pax as (
    select r.id as ride_id,
           coalesce(r.completed_at, r.departure_time) as done_at,
           round(coalesce(r.distance_km, 0))::numeric as km,   -- rounded KM, like the fare
           (not v_chk or coalesce(r.distance_km, 0) = 0 or coalesce(r.gps_km, 0) >= 0.7 * r.distance_km) as gps_ok,
           row_number() over (
             partition by b.passenger_id,
                          (coalesce(r.completed_at, r.departure_time) at time zone 'Asia/Kuala_Lumpur')::date
             order by coalesce(r.completed_at, r.departure_time)) as nth
    from rides r join bookings b on b.ride_id = r.id
    where r.driver_id = p_driver and r.status = 'completed'
      and b.status in ('accepted', 'completed')
  ),
  trips as (
    select ride_id, done_at, km,
           count(*) filter (where not v_chk or nth = 1)::integer as pax,
           bool_and(gps_ok) as gps_ok
    from pax group by ride_id, done_at, km
  ),
  pts as (
    select done_at, pax, case when gps_ok then km * pax else 0 end as p from trips
  )
  select
    coalesce(sum(p) filter (where done_at > v_now - interval '30 days'), 0),
    coalesce(sum(p) filter (where done_at > v_now - interval '30 days' and done_at <= v_now - interval '23 days'), 0),
    min(done_at) filter (where done_at > v_now - interval '30 days' and done_at <= v_now - interval '23 days' and p > 0),
    coalesce(sum(p), 0),
    coalesce(sum(pax), 0)::integer
  into v_pts, v_exp, v_first, v_life, v_seats
  from pts;

  v_pts := round(v_pts, 1);
  v_exp := round(v_exp, 1);
  v_level := nx_eco_level(v_pts);
  v_next := case v_level when 'none' then 'starter' when 'starter' then 'advocate' when 'advocate' then 'champion' end;
  points_30d := v_pts;
  level := v_level;
  next_level := v_next;
  points_to_next := case when v_next is null then 0 else greatest(round(nx_eco_target(v_next) - v_pts, 1), 0) end;
  expiring_points := v_exp;
  expiring_in_days := case when v_first is null then null
                           else greatest(ceil(extract(epoch from (v_first + interval '30 days' - v_now)) / 86400)::integer, 0) end;
  level_after_expiry := nx_eco_level(v_pts - v_exp);
  lifetime_km_saved := round(v_life, 1);
  seats_shared := v_seats;
  return next;
end $$;
revoke all on function public.driver_eco_stats_raw(uuid) from public, anon, authenticated;

-- Public wrapper: − 25 per upheld report (30 days), then the badge hold / ban.
drop function if exists public.driver_eco_stats(uuid);
create or replace function public.driver_eco_stats(p_driver uuid)
returns table (
  points_30d         numeric,
  level              text,
  next_level         text,
  points_to_next     numeric,
  expiring_points    numeric,
  expiring_in_days   integer,
  level_after_expiry text,
  lifetime_km_saved  numeric,
  seats_shared       integer,
  earned_level       text,
  held_until         timestamptz,
  banned             boolean,
  report_penalty     numeric
)
language plpgsql stable security definer set search_path = public
as $$
declare
  r       record;
  v_hold  record;
  v_ban   boolean;
  v_pen   numeric;
  v_pts   numeric;
  v_earn  text;
  v_level text;
  v_next  text;
  rank_of constant jsonb := '{"none":0,"starter":1,"advocate":2,"champion":3}';
begin
  if auth.uid() is null then
    raise exception 'Not signed in';
  end if;
  select * into r from driver_eco_stats_raw(p_driver);

  begin
    select 25 * count(*) into v_pen from reports
    where reported_user_id = p_driver
      and coalesce(action::text, '') in ('warned', 'suspended')
      and coalesce(resolved_at, created_at) > now() - interval '30 days';
  exception when others then
    v_pen := 0;   -- reports columns differ: never break the badge
  end;
  v_pts  := greatest(round(r.points_30d - coalesce(v_pen, 0), 1), 0);
  v_earn := nx_eco_level(v_pts);

  v_ban := exists (select 1 from user_penalties where user_id = p_driver and kind = 'ban' and lifted_at is null);
  select badge_to, badge_hold_until into v_hold from user_penalties
  where user_id = p_driver and kind = 'suspension' and lifted_at is null and badge_hold_until > now()
  order by badge_hold_until desc limit 1;

  v_level := v_earn;
  if v_ban then
    v_level := 'none';
  elsif v_hold.badge_to is not null and (rank_of ->> v_earn)::int > (rank_of ->> v_hold.badge_to)::int then
    v_level := v_hold.badge_to;
  end if;
  v_next := case v_level when 'none' then 'starter' when 'starter' then 'advocate' when 'advocate' then 'champion' end;

  points_30d         := v_pts;
  level              := v_level;
  next_level         := v_next;
  points_to_next     := case when v_next is null then 0 else greatest(round(nx_eco_target(v_next) - v_pts, 1), 0) end;
  expiring_points    := r.expiring_points;
  expiring_in_days   := r.expiring_in_days;
  level_after_expiry := case when v_level <> v_earn then v_level else nx_eco_level(v_pts - coalesce(r.expiring_points, 0)) end;
  lifetime_km_saved  := r.lifetime_km_saved;
  seats_shared       := r.seats_shared;
  earned_level       := v_earn;
  held_until         := case when v_level <> v_earn and not v_ban then v_hold.badge_hold_until end;
  banned             := v_ban;
  report_penalty     := coalesce(v_pen, 0);
  return next;
end $$;
revoke all on function public.driver_eco_stats(uuid) from public, anon;
grant execute on function public.driver_eco_stats(uuid) to authenticated;


-- ===========================================================================
-- 6. Admin · User Details · Ride History (+ everyone in a ride)
-- ===========================================================================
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
           (select coalesce(sum(coalesce(b.fare_locked, r.fare)), 0) from bookings b
            where b.ride_id = r.id and b.status::text in ('accepted', 'completed')),
           coalesce(nullif(r.trip_status, 'scheduled'), r.status::text)
    from rides r where r.driver_id = p_user
    union all
    select r.id, upper(left(r.id::text, 8)), r.departure_time,
           coalesce(r.pickup_location, '') || ' → ' || coalesce(r.destination, ''),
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
         coalesce(q.pickup_name, r.pickup_location), coalesce(q.dropoff_name, r.destination),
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


-- ===========================================================================
-- 7. Cron tick: + Gender Safety free cancels, + Join Requests expiry.
-- ===========================================================================
create or replace function public.expire_stale_items()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_result  jsonb := '{}'::jsonb;
  v_deleted int := 0;
  v_part    jsonb;
begin
  begin
    v_result := coalesce(public.nx_expire_stale_base(), '{}'::jsonb);
  exception when others then
    raise warning 'nx_expire_stale_base: %', sqlerrm;
  end;

  begin
    delete from ride_locations l
    using rides r
    where r.id = l.ride_id
      and (
        (r.trip_status = 'completed' and coalesce(r.completed_at, l.updated_at) < now() - interval '24 hours')
        or (r.trip_status in ('cancelled', 'expired') and l.updated_at < now() - interval '24 hours')
      );
    get diagnostics v_deleted = row_count;
    v_result := v_result || jsonb_build_object('trip_locations_deleted', v_deleted);
  exception when others then
    raise warning 'ride_locations clean-up: %', sqlerrm;
  end;

  begin
    v_part := public.nx_payment_tick();
    v_result := v_result || jsonb_build_object('payments', v_part);
  exception when others then
    raise warning 'nx_payment_tick: %', sqlerrm;
  end;

  begin
    v_part := public.nx_offer_tick();
    v_result := v_result || jsonb_build_object('offers', v_part);
  exception when others then
    raise warning 'nx_offer_tick: %', sqlerrm;
  end;

  begin
    update sos_alerts set share_token = null
    where coalesce(status, 'active') = 'active'
      and share_token is not null
      and created_at < now() - interval '24 hours';
    get diagnostics v_deleted = row_count;
    v_result := v_result || jsonb_build_object('sos_links_closed', v_deleted);
  exception when others then
    raise warning 'SOS clean-up: %', sqlerrm;
  end;

  -- Item 54: Gender Safety Rule free cancels when booking closes.
  begin
    v_result := v_result || public.nx_gender_tick();
  exception when others then
    raise warning 'nx_gender_tick: %', sqlerrm;
  end;

  -- Item 54: Join Requests with no reply in 10 min = Declined.
  begin
    v_result := v_result || public.nx_join_tick();
  exception when others then
    raise warning 'nx_join_tick: %', sqlerrm;
  end;

  return v_result;
end;
$$;

revoke all on function public.expire_stale_items() from public, anon, authenticated;


-- ===========================================================================
-- To turn the hidden trip checks ON later (GPS Verified + Fair Points):
--   update public.app_settings set trip_checks_enabled = true;
-- ===========================================================================

notify pgrst, 'reload schema';
