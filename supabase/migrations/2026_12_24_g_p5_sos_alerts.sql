-- ===========================================================================
-- NexRide, item 52 · Part 5: SOS AUTOMATIC ALERTS + I'M SAFE
--
--   One tap on SOS (no extra step):
--     · the admin SOS alert (sos_alerts insert, existing bell + push)
--     · the Emergency Contact by SMS, sent automatically from the phone
--       (SMS only: no WhatsApp, no Edge Function)
--   Live location every 5 s until "I'm Safe" or the admin's
--   "Mark as handled". Public page nexride-admin.web.app/sos/<token>
--   (map + last update only). The token stops working when the alert ends.
--
--   New columns on sos_alerts: share_token, live_lat, live_lng, live_at,
--                              safe_at, message
--   New table: sos_deliveries (one row per message sent / failed)
--   Functions: start_sos, update_sos_location, record_sos_delivery,
--              end_sos (I'm Safe), public_sos_location (no sign-in),
--              admin_sos_deliveries
--
-- Needs Parts 1–4 and 2026_12_24_b_terms_emergency_contacts.sql.
-- Also removes emergency_contacts.channel if an earlier version added it.
-- Run once in the SQL Editor. Safe to run again.
-- ===========================================================================

alter table public.sos_alerts add column if not exists share_token text;
alter table public.sos_alerts add column if not exists live_lat    double precision;
alter table public.sos_alerts add column if not exists live_lng    double precision;
alter table public.sos_alerts add column if not exists live_at     timestamptz;
alter table public.sos_alerts add column if not exists safe_at     timestamptz;
alter table public.sos_alerts add column if not exists message     text;

alter table public.emergency_contacts drop column if exists channel;

create unique index if not exists sos_alerts_share_token_uq
  on public.sos_alerts (share_token) where share_token is not null;


-- ===========================================================================
-- 1. sos_deliveries
-- ===========================================================================
create table if not exists public.sos_deliveries (
  id         uuid primary key default gen_random_uuid(),
  sos_id     uuid not null references public.sos_alerts (id) on delete cascade,
  channel    text not null default 'sms' check (channel in ('sms', 'admin')),
  kind       text not null default 'alert' check (kind in ('alert', 'safe')),
  status     text not null check (status in ('sent', 'failed', 'opened')),
  detail     text,
  created_at timestamptz not null default now()
);

-- An earlier version allowed whatsapp / sms_app: keep only sms + admin.
do $$
begin
  update public.sos_deliveries set channel = 'sms' where channel not in ('sms', 'admin');
  alter table public.sos_deliveries drop constraint if exists sos_deliveries_channel_check;
  alter table public.sos_deliveries add constraint sos_deliveries_channel_check
    check (channel in ('sms', 'admin'));
end $$;

create index if not exists sos_deliveries_sos_idx on public.sos_deliveries (sos_id, created_at);

alter table public.sos_deliveries enable row level security;

drop policy if exists sos_deliveries_select on public.sos_deliveries;
create policy sos_deliveries_select on public.sos_deliveries
  for select to authenticated
  using (public.nx_is_admin_user()
         or exists (select 1 from public.sos_alerts s where s.id = sos_id and s.user_id = auth.uid()));

revoke insert, update, delete on public.sos_deliveries from anon, authenticated;
grant select on public.sos_deliveries to authenticated;


-- ===========================================================================
-- 2. start_sos: the alert + the message for the Emergency Contact
-- ===========================================================================
create or replace function public.nx_sos_message(p_sos uuid)
returns text
language plpgsql stable security definer set search_path = public
as $$
declare
  s      sos_alerts%rowtype;
  v_name text;
  v_phone text;
  v_ride text := '';
  v_link text;
begin
  select * into s from sos_alerts where id = p_sos;
  select full_name, phone into v_name, v_phone from profiles where id = s.user_id;
  if s.ride_id is not null then
    select 'Ride with ' || coalesce(d.full_name, 'the driver') || ', '
           || btrim(coalesce(initcap(v.color), '') || ' ' || coalesce(initcap(v.vehicle_model), ''))
           || ' ' || coalesce(upper(v.registration_number), '') || '. '
    into v_ride
    from rides r
    left join profiles d on d.id = r.driver_id
    left join vehicles v on v.id = r.vehicle_id
    where r.id = s.ride_id;
  end if;
  v_link := 'https://nexride-admin.web.app/sos/' || s.share_token;
  return 'NEXRIDE SOS: ' || coalesce(v_name, 'A NexRide student')
         || case when coalesce(v_phone, '') <> '' then ' (' || v_phone || ')' else '' end
         || ' needs help. ' || coalesce(v_ride, '')
         || 'Live location: ' || v_link || ' · '
         || to_char(s.created_at at time zone 'Asia/Kuala_Lumpur', 'HH12:MI AM, DD Mon');
end $$;

revoke all on function public.nx_sos_message(uuid) from public, anon, authenticated;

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

  -- One active alert at a time: reuse it.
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
    'contact', jsonb_build_object('name', c.name, 'relationship', c.relationship,
                                  'phone', c.phone));
end $$;

revoke all on function public.start_sos(uuid, double precision, double precision) from public, anon;
grant execute on function public.start_sos(uuid, double precision, double precision) to authenticated;


-- ===========================================================================
-- 3. Live location (every 5 s) + delivery records
--    Returns the alert status, so the app stops when the admin handles it.
-- ===========================================================================
create or replace function public.update_sos_location(
  p_sos uuid, p_lat double precision, p_lng double precision
)
returns text
language plpgsql security definer set search_path = public
as $$
declare v_status text;
begin
  update sos_alerts set live_lat = p_lat, live_lng = p_lng, live_at = now()
  where id = p_sos and user_id = auth.uid() and coalesce(status, 'active') = 'active'
  returning coalesce(status, 'active') into v_status;
  if v_status is null then
    select coalesce(status, 'active') into v_status from sos_alerts where id = p_sos and user_id = auth.uid();
  end if;
  return coalesce(v_status, 'handled');
end $$;

create or replace function public.record_sos_delivery(
  p_sos uuid, p_channel text, p_status text, p_detail text default null, p_kind text default 'alert'
)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  if not exists (select 1 from sos_alerts where id = p_sos and user_id = auth.uid()) then
    raise exception using message = 'This alert could not be found.', hint = 'nexride_user';
  end if;
  insert into sos_deliveries (sos_id, channel, kind, status, detail)
  values (p_sos, p_channel, coalesce(p_kind, 'alert'), p_status, left(p_detail, 300));
end $$;

revoke all on function public.update_sos_location(uuid, double precision, double precision) from public, anon;
revoke all on function public.record_sos_delivery(uuid, text, text, text, text) from public, anon;
grant execute on function public.update_sos_location(uuid, double precision, double precision) to authenticated;
grant execute on function public.record_sos_delivery(uuid, text, text, text, text) to authenticated;


-- ===========================================================================
-- 4. I'm Safe: stops sharing (token ends), tells the admins.
--    The app then sends "<name> is safe now." to the Emergency Contact.
-- ===========================================================================
create or replace function public.end_sos(p_sos uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_name text := coalesce((select full_name from profiles where id = auth.uid()), 'The student');
  c      record;
begin
  update sos_alerts
  set status = 'handled', safe_at = now(), handled_at = coalesce(handled_at, now()),
      admin_note = coalesce(admin_note, 'Student tapped I''m Safe')
  where id = p_sos and user_id = auth.uid();
  if not found then
    raise exception using message = 'This alert could not be found.', hint = 'nexride_user';
  end if;

  begin
    insert into admin_notifications (type, title, body, link, urgent)
    values ('sos', v_name || ' is safe now', v_name || ' tapped I''m Safe and stopped the SOS.',
            '/sos/' || p_sos::text, false);
  exception when others then
    raise warning 'safe admin notification failed: %', sqlerrm;
  end;
  begin
    perform log_activity('sos', v_name || ' tapped I''m Safe', 'sos_alert', p_sos::text, '{}'::jsonb);
  exception when others then null;
  end;

  select coalesce(e.name, p.emergency_contact_name) as name,
         coalesce(e.phone, p.emergency_contact_phone) as phone
  into c
  from profiles p left join emergency_contacts e on e.user_id = p.id
  where p.id = auth.uid();

  return jsonb_build_object('message', v_name || ' is safe now.',
                            'contact', jsonb_build_object('name', c.name, 'phone', c.phone));
end $$;

revoke all on function public.end_sos(uuid) from public, anon;
grant execute on function public.end_sos(uuid) to authenticated;


-- ===========================================================================
-- 5. Public live location (no sign-in): map + last update only.
-- ===========================================================================
create or replace function public.public_sos_location(p_token text)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare s record;
begin
  if coalesce(length(p_token), 0) < 20 then
    return jsonb_build_object('status', 'not_found');
  end if;
  select a.status, a.live_lat, a.live_lng, a.live_at, a.lat, a.lng, a.created_at,
         split_part(coalesce(p.full_name, 'NexRide student'), ' ', 1) as first_name
  into s
  from sos_alerts a left join profiles p on p.id = a.user_id
  where a.share_token = p_token;
  if not found then
    return jsonb_build_object('status', 'not_found');
  end if;
  if coalesce(s.status, 'active') <> 'active' then
    return jsonb_build_object('status', 'ended', 'name', s.first_name);
  end if;
  return jsonb_build_object(
    'status', 'active', 'name', s.first_name,
    'lat', coalesce(s.live_lat, s.lat), 'lng', coalesce(s.live_lng, s.lng),
    'updated_at', coalesce(s.live_at, s.created_at), 'started_at', s.created_at);
end $$;

revoke all on function public.public_sos_location(text) from public;
grant execute on function public.public_sos_location(text) to anon, authenticated;


-- ===========================================================================
-- 6. Admin: deliveries of one alert ("Emergency Contact Alerted")
-- ===========================================================================
create or replace function public.admin_sos_deliveries(p_sos uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Only admins can do this.', hint = 'nexride_user';
  end if;
  return jsonb_build_object(
    'alert', (select jsonb_build_object('live_lat', live_lat, 'live_lng', live_lng, 'live_at', live_at,
                                        'safe_at', safe_at, 'share_token', share_token, 'message', message)
              from sos_alerts where id = p_sos),
    'contact', (select jsonb_build_object('name', coalesce(e.name, p.emergency_contact_name),
                                          'relationship', e.relationship,
                                          'phone', coalesce(e.phone, p.emergency_contact_phone))
                from sos_alerts a join profiles p on p.id = a.user_id
                left join emergency_contacts e on e.user_id = a.user_id
                where a.id = p_sos),
    'deliveries', coalesce((
      select jsonb_agg(jsonb_build_object('channel', channel, 'kind', kind, 'status', status,
                                          'detail', detail, 'created_at', created_at)
                       order by created_at)
      from sos_deliveries where sos_id = p_sos), '[]'::jsonb));
end $$;

revoke all on function public.admin_sos_deliveries(uuid) from public, anon;
grant execute on function public.admin_sos_deliveries(uuid) to authenticated;

grant execute on function public.start_sos(uuid, double precision, double precision) to authenticated;
grant execute on function public.public_sos_location(text) to anon, authenticated;
notify pgrst, 'reload schema';
