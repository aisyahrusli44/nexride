-- ===========================================================================
-- NexRide - item 34: push notifications (phone + admin web)
--
-- NEW TABLES (asked for in item 34): device_tokens, notification_prefs.
--
-- How a push is sent:
--   trigger / cron job  ->  public.nx_push(...)  ->  pg_net HTTP POST  ->
--   Edge Function "send-push"  ->  Firebase Cloud Messaging (HTTP v1)
-- The Edge Function skips people who switched that type off
-- (Safety alerts can't be switched off).
--
-- BEFORE running this file:
--   1. Deploy the Edge Function and set its secrets (see the report).
--   2. Put two values in Supabase Vault (Dashboard -> Project Settings ->
--      Vault, or run the two lines below with your own values):
--        select vault.create_secret('https://<project-ref>.supabase.co/functions/v1/send-push', 'push_function_url');
--        select vault.create_secret('<same value as the PUSH_SECRET secret>', 'push_secret');
--      Without them nothing is sent, and nothing breaks.
--
-- Run once in the SQL editor. Safe to run more than once.
-- ===========================================================================

create extension if not exists pg_net;


-- ===========================================================================
-- 1. device_tokens: one row per phone / browser
-- ===========================================================================
create table if not exists public.device_tokens (
  token       text primary key,
  user_id     uuid not null references auth.users (id) on delete cascade,
  platform    text not null check (platform in ('android', 'web')),
  updated_at  timestamptz not null default now()
);
create index if not exists device_tokens_user_idx on public.device_tokens (user_id);

alter table public.device_tokens enable row level security;

drop policy if exists device_tokens_own on public.device_tokens;
create policy device_tokens_own on public.device_tokens
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

grant select, insert, update, delete on public.device_tokens to authenticated;

-- Save this phone's token for the signed-in user. If another account used
-- this phone before, the token moves to the new account.
create or replace function public.register_device_token(p_token text, p_platform text)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  if auth.uid() is null or coalesce(p_token, '') = '' then
    return;
  end if;
  insert into public.device_tokens (token, user_id, platform, updated_at)
  values (p_token, auth.uid(), p_platform, now())
  on conflict (token) do update
    set user_id = excluded.user_id,
        platform = excluded.platform,
        updated_at = now();
end $$;

create or replace function public.unregister_device_token(p_token text)
returns void
language sql security definer set search_path = public
as $$
  delete from public.device_tokens
  where token = p_token and user_id = auth.uid();
$$;

revoke all on function public.register_device_token(text, text) from public, anon;
revoke all on function public.unregister_device_token(text) from public, anon;
grant execute on function public.register_device_token(text, text) to authenticated;
grant execute on function public.unregister_device_token(text) to authenticated;


-- ===========================================================================
-- 2. notification_prefs: Profile -> Notifications switches
--    No row = everything on.
-- ===========================================================================
create table if not exists public.notification_prefs (
  user_id          uuid primary key references auth.users (id) on delete cascade,
  booking_updates  boolean not null default true,
  new_messages     boolean not null default true,
  ride_reminders   boolean not null default true,
  safety_alerts    boolean not null default true check (safety_alerts),
  updated_at       timestamptz not null default now()
);

alter table public.notification_prefs enable row level security;

drop policy if exists notification_prefs_own on public.notification_prefs;
create policy notification_prefs_own on public.notification_prefs
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

grant select, insert, update on public.notification_prefs to authenticated;


-- ===========================================================================
-- 3. Sender + small helpers (database only, not callable from the app)
-- ===========================================================================

-- p_category: booking | messages | reminders | safety | general
-- p_platform: null = every device, 'web' = admin browsers only
create or replace function public.nx_push(
  p_users    uuid[],
  p_title    text,
  p_body     text,
  p_type     text,
  p_category text,
  p_route    text,
  p_id       text,
  p_urgent   boolean default false,
  p_platform text default null
)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_url    text;
  v_secret text;
begin
  if p_users is null or cardinality(p_users) = 0 then
    return;
  end if;
  select decrypted_secret into v_url
  from vault.decrypted_secrets where name = 'push_function_url' limit 1;
  select decrypted_secret into v_secret
  from vault.decrypted_secrets where name = 'push_secret' limit 1;
  if v_url is null or v_secret is null then
    return;   -- push not set up yet
  end if;
  perform net.http_post(
    url     := v_url,
    headers := jsonb_build_object(
                 'Content-Type', 'application/json',
                 'x-push-secret', v_secret),
    body    := jsonb_build_object(
                 'user_ids', to_jsonb(p_users),
                 'title',    p_title,
                 'body',     p_body,
                 'type',     p_type,
                 'category', p_category,
                 'urgent',   p_urgent,
                 'platform', p_platform,
                 'data',     jsonb_build_object('route', coalesce(p_route, ''),
                                                'id',    coalesce(p_id, ''))));
exception when others then
  raise warning 'nx_push failed: %', sqlerrm;   -- never block the action
end $$;

-- "Amir" from "Amir bin Hassan".
create or replace function public.nx_first_name(p_user uuid)
returns text
language sql stable security definer set search_path = public
as $$
  select coalesce(
    nullif(split_part(trim((select full_name from public.profiles where id = p_user)), ' ', 1), ''),
    'Someone');
$$;

-- "KSAS → KSAJS"
create or replace function public.nx_ride_route(p_ride uuid)
returns text
language sql stable security definer set search_path = public
as $$
  select coalesce(
    (select coalesce(r.pickup_location, '?') || ' → ' || coalesce(r.destination, '?')
     from public.rides r where r.id = p_ride),
    'Your ride');
$$;

-- "Today 5:00 PM", "Tomorrow 8:30 AM", "Fri 12 Dec 9:00 AM" (Malaysia time)
create or replace function public.nx_ride_when(p_ride uuid)
returns text
language sql stable security definer set search_path = public
as $$
  select case
    when t is null then ''
    when t::date = (now() at time zone 'Asia/Kuala_Lumpur')::date
      then 'Today ' || trim(to_char(t, 'FMHH12:MI AM'))
    when t::date = (now() at time zone 'Asia/Kuala_Lumpur')::date + 1
      then 'Tomorrow ' || trim(to_char(t, 'FMHH12:MI AM'))
    else trim(to_char(t, 'Dy FMDD Mon FMHH12:MI AM'))
  end
  from (select (select departure_time from public.rides where id = p_ride)
               at time zone 'Asia/Kuala_Lumpur' as t) x;
$$;

revoke all on function public.nx_push(uuid[], text, text, text, text, text, text, boolean, text)
  from public, anon, authenticated;
revoke all on function public.nx_first_name(uuid) from public, anon, authenticated;
revoke all on function public.nx_ride_route(uuid) from public, anon, authenticated;
revoke all on function public.nx_ride_when(uuid) from public, anon, authenticated;


-- ===========================================================================
-- 4. TRIGGERS
-- ===========================================================================

-- 4a. Bookings: new request (driver), accepted / declined / cancelled /
--     expired, payment marked paid (driver) / confirmed (passenger).
create or replace function public._push_bookings()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_driver uuid;
  v_ride_status text;
  v_route text := public.nx_ride_route(new.ride_id);
  v_when  text := public.nx_ride_when(new.ride_id);
  v_trip  text;
  v_st    text := new.status::text;
  v_old   text := case when tg_op = 'UPDATE' then old.status::text end;
  v_pay   text := new.payment_status::text;
  v_opay  text := case when tg_op = 'UPDATE' then old.payment_status::text end;
begin
  select driver_id, status::text into v_driver, v_ride_status
  from public.rides where id = new.ride_id;
  v_trip := v_route || case when v_when <> '' then ' · ' || v_when else '' end;

  -- New booking request -> driver
  if tg_op = 'INSERT' then
    if v_st = 'pending' and v_driver is not null then
      perform public.nx_push(array[v_driver],
        'New booking request',
        public.nx_first_name(new.passenger_id) || ' wants to join ' || v_trip || '.',
        'booking_request', 'booking', 'booking_requests', new.id::text);
    end if;
    return new;
  end if;

  if v_st is distinct from v_old then
    if v_st = 'accepted' then
      perform public.nx_push(array[new.passenger_id],
        public.nx_first_name(v_driver) || ' accepted your booking',
        v_trip || '. Tap to view.',
        'booking_accepted', 'booking', 'booking', new.id::text);
    elsif v_st in ('rejected', 'declined') then
      perform public.nx_push(array[new.passenger_id],
        'Booking declined',
        public.nx_first_name(v_driver) || ' can''t take you on ' || v_trip || '.',
        'booking_rejected', 'booking', 'booking', new.id::text);
    elsif v_st = 'cancelled' then
      if auth.uid() is not null and auth.uid() = new.passenger_id then
        -- Passenger cancelled -> driver
        perform public.nx_push(array[v_driver],
          'Booking cancelled',
          public.nx_first_name(new.passenger_id) || ' cancelled their seat on ' || v_trip || '.',
          'booking_cancelled', 'booking', 'driver_ride', new.ride_id::text);
      elsif coalesce(v_ride_status, '') <> 'cancelled' then
        -- Driver / system cancelled this booking -> passenger
        perform public.nx_push(array[new.passenger_id],
          'Booking cancelled',
          'Your booking for ' || v_trip || ' was cancelled.',
          'booking_cancelled', 'booking', 'booking', new.id::text);
      end if;
    elsif v_st = 'expired' and v_old = 'pending' then
      perform public.nx_push(array[new.passenger_id],
        'Booking expired',
        'No reply in time for ' || v_trip || '. Try another ride.',
        'booking_expired', 'booking', 'booking', new.id::text);
    end if;
  end if;

  if v_pay is distinct from v_opay then
    if v_pay = 'rider_marked_paid' and v_driver is not null then
      perform public.nx_push(array[v_driver],
        'Payment marked as paid',
        public.nx_first_name(new.passenger_id) || ' paid for ' || v_route || '. Tap to confirm.',
        'payment_paid', 'booking', 'confirm_payments', new.ride_id::text);
    elsif v_pay = 'confirmed' then
      perform public.nx_push(array[new.passenger_id],
        'Payment confirmed',
        public.nx_first_name(v_driver) || ' confirmed your payment for ' || v_route || '.',
        'payment_confirmed', 'booking', 'booking', new.id::text);
    end if;
  end if;
  return new;
exception when others then
  raise warning '_push_bookings: %', sqlerrm;
  return new;
end $$;

drop trigger if exists push_bookings on public.bookings;
create trigger push_bookings
  after insert or update of status, payment_status on public.bookings
  for each row execute function public._push_bookings();


-- 4b. Ride cancelled by the driver -> its passengers
create or replace function public._push_rides()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_users uuid[];
begin
  if new.status::text = 'cancelled' and old.status::text is distinct from 'cancelled' then
    select array_agg(distinct b.passenger_id) into v_users
    from public.bookings b
    where b.ride_id = new.id and b.status::text in ('pending', 'accepted');
    perform public.nx_push(v_users,
      'Ride cancelled',
      public.nx_first_name(new.driver_id) || ' cancelled ' || public.nx_ride_route(new.id)
        || ' · ' || public.nx_ride_when(new.id) || '. Please book another ride.',
      'ride_cancelled', 'booking', 'activity', new.id::text);
  end if;
  return new;
exception when others then
  raise warning '_push_rides: %', sqlerrm;
  return new;
end $$;

drop trigger if exists push_rides on public.rides;
create trigger push_rides
  after update of status on public.rides
  for each row execute function public._push_rides();


-- 4c. New chat message -> the other person in the booking.
--     (If they have this chat open, the app hides it.)
create or replace function public._push_messages()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_passenger uuid;
  v_driver    uuid;
  v_to        uuid;
begin
  select b.passenger_id, r.driver_id into v_passenger, v_driver
  from public.bookings b join public.rides r on r.id = b.ride_id
  where b.id = new.booking_id;
  v_to := case when new.sender_id = v_passenger then v_driver else v_passenger end;
  if v_to is null or v_to = new.sender_id then
    return new;
  end if;
  perform public.nx_push(array[v_to],
    public.nx_first_name(new.sender_id),
    left(coalesce(new.content, 'Sent you a message.'), 140),
    'message', 'messages', 'chat', new.booking_id::text);
  return new;
exception when others then
  raise warning '_push_messages: %', sqlerrm;
  return new;
end $$;

drop trigger if exists push_messages on public.messages;
create trigger push_messages
  after insert on public.messages
  for each row execute function public._push_messages();


-- 4d. Driver arrived (driver's live location within 80 m of the pickup)
--     -> accepted passengers, once per booking.
create or replace function public._push_driver_arrived()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_lat double precision;
  v_lng double precision;
  v_pickup text;
  v_dep timestamptz;
  v_driver uuid;
  b record;
  v_title text;
begin
  select l.latitude, l.longitude, r.pickup_location, r.departure_time, r.driver_id
    into v_lat, v_lng, v_pickup, v_dep, v_driver
  from public.rides r
  left join public.campus_locations l on l.id = r.pickup_location_id
  where r.id = new.ride_id;
  if v_lat is null or new.lat is null
     or v_dep < now() - interval '2 hours' or v_dep > now() + interval '2 hours' then
    return new;
  end if;
  -- Distance in metres (equirectangular, fine for 80 m).
  if 6371000 * sqrt(
       power(radians(new.lat - v_lat), 2) +
       power(radians(new.lng - v_lng) * cos(radians(v_lat)), 2)) > 80 then
    return new;
  end if;
  v_title := public.nx_first_name(v_driver) || ' has arrived';
  for b in
    select id, passenger_id from public.bookings
    where ride_id = new.ride_id and status::text = 'accepted'
      and not exists (select 1 from public.notifications n
                      where n.booking_id = bookings.id and n.title = v_title)
  loop
    perform public.nx_notify(b.passenger_id, v_title,
      'Look for the car at ' || coalesce(v_pickup, 'the pickup point') || '.',
      'ride_started', b.id);
    perform public.nx_push(array[b.passenger_id], v_title,
      'Look for the car at ' || coalesce(v_pickup, 'the pickup point') || '.',
      'driver_arrived', 'reminders', 'track', b.id::text);
  end loop;
  return new;
exception when others then
  raise warning '_push_driver_arrived: %', sqlerrm;
  return new;
end $$;

drop trigger if exists push_driver_arrived on public.driver_locations;
create trigger push_driver_arrived
  after insert or update of lat, lng on public.driver_locations
  for each row execute function public._push_driver_arrived();


-- 4e. High demand on a route (6+ open requests today) -> verified drivers,
--     at most once per route per day.
create or replace function public._push_demand()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_count int;
  v_from text;
  v_to text;
  v_title text;
  v_users uuid[];
  v_today date := (now() at time zone 'Asia/Kuala_Lumpur')::date;
begin
  if new.status::text <> 'open' or new.travel_date <> v_today then
    return new;
  end if;
  select count(*) into v_count from public.ride_requests
  where status::text = 'open' and travel_date = v_today
    and pickup_location_id = new.pickup_location_id
    and destination_location_id is not distinct from new.destination_location_id;
  if v_count < 6 then
    return new;
  end if;
  select location_name into v_from from public.campus_locations where id = new.pickup_location_id;
  select location_name into v_to   from public.campus_locations where id = new.destination_location_id;
  v_title := 'High demand: ' || coalesce(v_from, 'Pickup') || ' → ' || coalesce(v_to, 'Destination');

  select array_agg(distinct v.user_id) into v_users
  from public.driver_verifications v
  where v.status::text = 'approved'
    and v.user_id <> new.passenger_id
    and not exists (select 1 from public.notifications n
                    where n.user_id = v.user_id and n.title = v_title
                      and n.created_at >= v_today::timestamp at time zone 'Asia/Kuala_Lumpur');
  if v_users is null then
    return new;
  end if;
  perform public.nx_notify(u, v_title,
    v_count || ' students are looking for a ride today. Offer your seats.', 'demand', null)
  from unnest(v_users) u;
  perform public.nx_push(v_users, v_title,
    v_count || ' students are looking for a ride today. Offer your seats.',
    'demand', 'reminders', 'demand', null);
  return new;
exception when others then
  raise warning '_push_demand: %', sqlerrm;
  return new;
end $$;

drop trigger if exists push_demand on public.ride_requests;
create trigger push_demand
  after insert on public.ride_requests
  for each row execute function public._push_demand();


-- 4f. Admin notifications (item 33) -> admins' browsers.
create or replace function public._push_admin()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_users uuid[];
begin
  if new.type = 'announcement' then
    return new;   -- the admin sent it, no push needed
  end if;
  select array_agg(id) into v_users from public.profiles where role = 'admin';
  perform public.nx_push(v_users, new.title, coalesce(new.body, ''),
    'admin_' || new.type,
    case when new.type = 'sos' then 'safety' else 'general' end,
    coalesce(new.link, '/notifications'), new.id::text,
    new.urgent or new.type = 'sos', 'web');
  return new;
exception when others then
  raise warning '_push_admin: %', sqlerrm;
  return new;
end $$;

drop trigger if exists push_admin on public.admin_notifications;
create trigger push_admin
  after insert on public.admin_notifications
  for each row execute function public._push_admin();


-- 4g. Other in-app notifications that should also reach the phone:
--     announcements, verification results, warnings / suspensions, report
--     outcomes. (Booking, chat, payment pushes come from 4a-4e, not here.)
create or replace function public._push_from_notifications()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_type  text := lower(coalesce(new.type::text, ''));
  v_title text := lower(coalesce(new.title, ''));
  v_cat   text;
begin
  if v_type = 'announcement' then
    v_cat := 'general';
  elsif v_type in ('warning', 'suspension') or v_title like '%suspend%' or v_title like '%warning%' then
    v_cat := 'safety';
  elsif v_type = 'verification' or v_title like '%verif%' then
    v_cat := 'general';
  elsif v_type = 'report' then
    v_cat := 'general';
  else
    return new;
  end if;
  perform public.nx_push(array[new.user_id], new.title, coalesce(new.message, ''),
    coalesce(nullif(v_type, ''), 'general'), v_cat, 'notifications', new.id::text,
    false, 'android');
  return new;
exception when others then
  raise warning '_push_from_notifications: %', sqlerrm;
  return new;
end $$;

drop trigger if exists push_from_notifications on public.notifications;
create trigger push_from_notifications
  after insert on public.notifications
  for each row execute function public._push_from_notifications();


-- ===========================================================================
-- 5. Ride reminder: 15 minutes before departure (pg_cron, every 5 minutes)
-- ===========================================================================
create or replace function public.nx_ride_reminders()
returns void
language plpgsql security definer set search_path = public
as $$
declare
  b record;
  v_title constant text := 'Your ride starts in 15 minutes';
begin
  for b in
    select bk.id, bk.passenger_id, bk.ride_id
    from public.bookings bk
    join public.rides r on r.id = bk.ride_id
    where bk.status::text = 'accepted'
      and r.status::text not in ('cancelled', 'expired', 'completed')
      and r.departure_time between now() + interval '5 minutes'
                               and now() + interval '16 minutes'
      and not exists (select 1 from public.notifications n
                      where n.booking_id = bk.id and n.title = v_title)
  loop
    perform public.nx_notify(b.passenger_id, v_title,
      public.nx_ride_route(b.ride_id) || ' · ' || public.nx_ride_when(b.ride_id)
        || '. Be at the pickup point on time.',
      'ride_reminder', b.id);
    perform public.nx_push(array[b.passenger_id], v_title,
      public.nx_ride_route(b.ride_id) || ' · ' || public.nx_ride_when(b.ride_id)
        || '. Be at the pickup point on time.',
      'ride_reminder', 'reminders', 'booking', b.id::text);
  end loop;
end $$;

revoke all on function public.nx_ride_reminders() from public, anon, authenticated;

create extension if not exists pg_cron with schema pg_catalog;
select cron.unschedule(jobid) from cron.job where jobname = 'nexride-ride-reminders';
select cron.schedule('nexride-ride-reminders', '*/5 * * * *',
  $$select public.nx_ride_reminders();$$);


-- ===========================================================================
-- 6. Realtime is not needed for these tables.
-- ===========================================================================
notify pgrst, 'reload schema';


-- ===========================================================================
-- TEST: send a push to yourself (replace the email with yours).
-- ===========================================================================
-- select public.nx_push(
--   array[(select id from auth.users where email = 'you@siswa.upsi.edu.my')],
--   'Test from NexRide', 'Push notifications are working.',
--   'test', 'safety', 'notifications', null, false, null);
--
-- See what was sent (pg_net log):
-- select id, status_code, left(content::text, 300) as reply, created
-- from net._http_response order by created desc limit 5;
--
-- Your saved devices:
-- select token is not null as has_token, platform, updated_at
-- from public.device_tokens
-- where user_id = (select id from auth.users where email = 'you@siswa.upsi.edu.my');
