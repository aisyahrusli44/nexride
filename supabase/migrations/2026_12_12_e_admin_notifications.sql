-- ===========================================================================
-- NexRide - item 33: admin notifications (web admin bell)
--
-- NEW TABLE: public.admin_notifications (approved in item 33).
-- Rows are created automatically by triggers:
--   - new SOS alert                  (sos_alerts insert, urgent)
--   - new driver verification        (driver_verifications insert)
--   - new report                     (reports insert, SOS rows skipped)
--   - payment marked "not received"  (bookings.payment_status -> 'disputed')
--   - announcement sent              (notifications insert with type
--                                     'announcement', one row per send)
-- Only admins can read or update the table. Triggers write as the owner.
-- Run once in the Supabase SQL editor. Safe to run more than once.
-- ===========================================================================


-- 1. TABLE ------------------------------------------------------------------
create table if not exists public.admin_notifications (
  id          uuid primary key default gen_random_uuid(),
  type        text not null
              check (type in ('sos', 'driver_verification', 'report',
                              'payment', 'announcement')),
  title       text not null,
  body        text,
  link        text,               -- web route, e.g. /sos/<id>
  is_read     boolean not null default false,
  urgent      boolean not null default false,
  created_at  timestamptz not null default now()
);

create index if not exists admin_notifications_created_idx
  on public.admin_notifications (created_at desc);
create index if not exists admin_notifications_unread_idx
  on public.admin_notifications (is_read) where not is_read;


-- 2. RLS: only admins can select / update ----------------------------------
alter table public.admin_notifications enable row level security;

drop policy if exists admin_notifications_select on public.admin_notifications;
create policy admin_notifications_select on public.admin_notifications
  for select to authenticated
  using (exists (select 1 from public.profiles p
                 where p.id = auth.uid() and p.role = 'admin'));

drop policy if exists admin_notifications_update on public.admin_notifications;
create policy admin_notifications_update on public.admin_notifications
  for update to authenticated
  using (exists (select 1 from public.profiles p
                 where p.id = auth.uid() and p.role = 'admin'))
  with check (exists (select 1 from public.profiles p
                      where p.id = auth.uid() and p.role = 'admin'));

grant select, update on public.admin_notifications to authenticated;


-- 3. HELPERS ----------------------------------------------------------------
create or replace function public._admin_person(p_id uuid)
returns text
language sql stable security definer set search_path = public
as $$
  select coalesce(
    (select nullif(trim(full_name), '') from public.profiles where id = p_id),
    'A student');
$$;

create or replace function public._admin_route(p_ride uuid)
returns text
language sql stable security definer set search_path = public
as $$
  select coalesce(r.pickup_location, '?') || ' → ' || coalesce(r.destination, '?')
  from public.rides r where r.id = p_ride;
$$;


-- Helpers are for the triggers only, not callable from the app.
revoke all on function public._admin_person(uuid) from public, anon, authenticated;
revoke all on function public._admin_route(uuid) from public, anon, authenticated;


-- 4. TRIGGERS ---------------------------------------------------------------

-- 4a. SOS alert (urgent)
create or replace function public._admin_notify_sos()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  insert into public.admin_notifications (type, title, body, link, urgent)
  values (
    'sos',
    'Active SOS from ' || public._admin_person(new.user_id),
    coalesce(public._admin_route(new.ride_id), 'No ride linked. Open the alert now.'),
    '/sos/' || new.id,
    true);
  return new;
exception when others then
  return new;   -- never block the SOS itself
end $$;

drop trigger if exists admin_notify_sos on public.sos_alerts;
create trigger admin_notify_sos
  after insert on public.sos_alerts
  for each row execute function public._admin_notify_sos();

-- 4b. Driver verification submitted
create or replace function public._admin_notify_verification()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  insert into public.admin_notifications (type, title, body, link)
  values (
    'driver_verification',
    'New driver verification',
    public._admin_person(new.user_id) || ' sent documents for review.',
    '/drivers');
  return new;
exception when others then
  return new;
end $$;

drop trigger if exists admin_notify_verification on public.driver_verifications;
create trigger admin_notify_verification
  after insert on public.driver_verifications
  for each row execute function public._admin_notify_verification();

-- 4c. New report (old-style SOS rows skipped: they have their own trigger)
create or replace function public._admin_notify_report()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_cat text := coalesce(new.category::text, 'other');
begin
  if lower(trim(coalesce(new.details, ''))) like 'sos alert%' then
    return new;
  end if;
  insert into public.admin_notifications (type, title, body, link, urgent)
  values (
    'report',
    'New ' || case v_cat
                when 'payment'   then 'payment report'
                when 'safety'    then 'safety report'
                when 'behaviour' then 'behaviour report'
                else 'report' end,
    'From ' || public._admin_person(new.reporter_id)
      || coalesce(' · ' || left(nullif(trim(new.details), ''), 80), ''),
    '/reports',
    v_cat = 'safety');
  return new;
exception when others then
  return new;
end $$;

drop trigger if exists admin_notify_report on public.reports;
create trigger admin_notify_report
  after insert on public.reports
  for each row execute function public._admin_notify_report();

-- 4d. Payment marked "not received" by the driver
create or replace function public._admin_notify_payment()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if new.payment_status::text = 'disputed'
     and old.payment_status::text is distinct from 'disputed' then
    insert into public.admin_notifications (type, title, body, link)
    values (
      'payment',
      'Payment not received',
      public._admin_person(new.passenger_id) || ' · '
        || coalesce(public._admin_route(new.ride_id), 'Ride'),
      null);
  end if;
  return new;
exception when others then
  return new;
end $$;

drop trigger if exists admin_notify_payment on public.bookings;
create trigger admin_notify_payment
  after update of payment_status on public.bookings
  for each row execute function public._admin_notify_payment();

-- 4e. Announcement sent. admin_announce writes one notification per user,
-- so only the first one in 5 minutes with the same title makes a row here.
create or replace function public._admin_notify_announcement()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if coalesce(new.type::text, '') <> 'announcement' then
    return new;
  end if;
  if exists (select 1 from public.admin_notifications a
             where a.type = 'announcement'
               and a.title = 'Announcement sent: ' || coalesce(new.title, '')
               and a.created_at > now() - interval '5 minutes') then
    return new;
  end if;
  insert into public.admin_notifications (type, title, body, link, is_read)
  values (
    'announcement',
    'Announcement sent: ' || coalesce(new.title, ''),
    left(coalesce(new.message, ''), 140),
    '/announcement',
    false);
  return new;
exception when others then
  return new;
end $$;

drop trigger if exists admin_notify_announcement on public.notifications;
create trigger admin_notify_announcement
  after insert on public.notifications
  for each row execute function public._admin_notify_announcement();


-- 5. REALTIME ---------------------------------------------------------------
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public' and tablename = 'admin_notifications'
  ) then
    execute 'alter publication supabase_realtime add table public.admin_notifications';
  end if;
end $$;

notify pgrst, 'reload schema';

-- Check: after a test SOS, this shows the new row.
-- select type, title, body, link, urgent, created_at
-- from public.admin_notifications order by created_at desc limit 10;
