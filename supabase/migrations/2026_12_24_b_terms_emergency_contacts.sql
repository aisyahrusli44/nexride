-- ===========================================================================
-- NexRide, item 51: Terms & Conditions acceptance + Emergency Contact table
--
--   1. profiles.terms_version + profiles.terms_accepted_at (new columns,
--      asked for in item 51).
--   2. accept_terms(): saves the current Terms version for the signed-in
--      user and writes "Accepted Terms & Conditions v1.0" to the activity log.
--   3. emergency_contacts (new table, asked for in item 51):
--      user_id (pk), name, relationship, phone. SOS alerts go by SMS only.
--      Owner can read and change their own row; admins can read every row.
--   4. The contact is copied to profiles.emergency_contact_name/_phone on
--      every save, so the SOS screens and admin_list_sos keep working.
--   5. One-time copy of the contacts already saved on profiles.
--
-- Needs 2026_12_24_settings_activity_log.sql (app_settings, log_activity).
-- Run once in the SQL Editor. Safe to run again.
-- ===========================================================================


-- ===========================================================================
-- 1. Terms columns on profiles
-- ===========================================================================
alter table public.profiles add column if not exists terms_version     text;
alter table public.profiles add column if not exists terms_accepted_at timestamptz;


-- ===========================================================================
-- 2. accept_terms
--    The version always comes from app_settings (never from the app).
--    p_accepted_at: when the student ticked the boxes at Create Account
--    (before the email was verified). Only used if it is in the last 30 days.
-- ===========================================================================
create or replace function public.accept_terms(p_accepted_at timestamptz default null)
returns text
language plpgsql security definer set search_path = public
as $$
declare
  v_uid     uuid := auth.uid();
  v_version text;
  v_at      timestamptz := now();
begin
  if v_uid is null then
    raise exception 'Please sign in first.' using hint = 'nexride_user';
  end if;

  select coalesce(nullif(btrim(s.terms_version), ''), '1.0') into v_version
  from public.app_settings s limit 1;
  v_version := coalesce(v_version, '1.0');

  if p_accepted_at is not null
     and p_accepted_at <= now()
     and p_accepted_at > now() - interval '30 days' then
    v_at := p_accepted_at;
  end if;

  update public.profiles
  set terms_version = v_version, terms_accepted_at = v_at
  where id = v_uid;

  begin
    perform public.log_activity(
      'account',
      'Accepted Terms & Conditions v' || v_version,
      'terms', v_version,
      jsonb_build_object('accepted_at', v_at));
  exception when others then
    raise warning 'accept_terms log: %', sqlerrm;   -- never block acceptance
  end;

  return v_version;
end $$;

revoke all on function public.accept_terms(timestamptz) from public, anon;
grant execute on function public.accept_terms(timestamptz) to authenticated;


-- ===========================================================================
-- 3. emergency_contacts
-- ===========================================================================
create table if not exists public.emergency_contacts (
  user_id       uuid        primary key references auth.users (id) on delete cascade,
  name          text        not null,
  relationship  text        not null default '',
  phone         text        not null,
  updated_at    timestamptz not null default now()
);

-- SMS only (item 52 update): no "Send SOS Alert by" choice any more.
alter table public.emergency_contacts drop column if exists channel;

alter table public.emergency_contacts enable row level security;

-- Owner: read and change their own row.
drop policy if exists emergency_contacts_owner on public.emergency_contacts;
create policy emergency_contacts_owner on public.emergency_contacts
  for all to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid());

-- Admins: read every row (SOS handling).
drop policy if exists emergency_contacts_admin_read on public.emergency_contacts;
create policy emergency_contacts_admin_read on public.emergency_contacts
  for select to authenticated
  using (public.nx_is_admin_user());

revoke all on public.emergency_contacts from anon;
grant select, insert, update, delete on public.emergency_contacts to authenticated;


-- ===========================================================================
-- 4. Keep profiles.emergency_contact_* in step (SOS + admin_list_sos use them)
-- ===========================================================================
create or replace function public._emergency_contact_sync()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if tg_op = 'DELETE' then
    update public.profiles
    set emergency_contact_name = null, emergency_contact_phone = null
    where id = old.user_id;
    return old;
  end if;

  new.name         := btrim(new.name);
  new.relationship := btrim(coalesce(new.relationship, ''));
  new.phone        := btrim(new.phone);
  new.updated_at   := now();

  update public.profiles
  set emergency_contact_name  = new.name,
      emergency_contact_phone = new.phone
  where id = new.user_id;
  return new;
end $$;

drop trigger if exists emergency_contact_sync on public.emergency_contacts;
create trigger emergency_contact_sync
  before insert or update or delete on public.emergency_contacts
  for each row execute function public._emergency_contact_sync();


-- ===========================================================================
-- 5. One-time copy of contacts already saved on profiles
--    (relationship unknown for these)
-- ===========================================================================
insert into public.emergency_contacts (user_id, name, relationship, phone)
select p.id,
       coalesce(nullif(btrim(p.emergency_contact_name), ''), 'Emergency Contact'),
       '',
       btrim(p.emergency_contact_phone)
from public.profiles p
where coalesce(btrim(p.emergency_contact_phone), '') <> ''
  and exists (select 1 from auth.users u where u.id = p.id)
on conflict (user_id) do nothing;


notify pgrst, 'reload schema';


-- ===========================================================================
-- How to check
-- ===========================================================================
--   select id, full_name, terms_version, terms_accepted_at from public.profiles
--   order by terms_accepted_at desc nulls last limit 10;
--   select * from public.emergency_contacts limit 10;
--   select * from public.activity_log where target_type = 'terms' order by id desc;
-- Show the Terms again to everyone (new version):
--   update public.app_settings set terms_version = '1.1';
