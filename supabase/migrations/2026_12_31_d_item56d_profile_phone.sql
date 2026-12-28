-- ===========================================================================
-- Item 56d – Edit Profile: Phone Number
--   · profiles.phone (text, null allowed), saved as E.164, e.g. +60123456789
--   · one account per phone number (unique where not null)
--   · log_activity when a user changes their own phone
-- Who can see it: unchanged. The app only reads a user's own phone, and only
-- admin pages show other users' phones.
-- Safe to run again.
-- ===========================================================================
alter table public.profiles add column if not exists phone text;

-- Tidy old values so the unique check compares like with like:
-- "0123456789" / "60123456789" / "+60 12-345 6789" -> "+60123456789".
update public.profiles
set phone = '+60' || regexp_replace(regexp_replace(regexp_replace(phone, '[^0-9]', '', 'g'), '^60', ''), '^0', '')
where phone is not null
  and regexp_replace(regexp_replace(regexp_replace(phone, '[^0-9]', '', 'g'), '^60', ''), '^0', '') ~ '^1[0-9]{8,9}$'
  and phone <> '+60' || regexp_replace(regexp_replace(regexp_replace(phone, '[^0-9]', '', 'g'), '^60', ''), '^0', '');
update public.profiles set phone = null where phone is not null and btrim(phone) = '';

do $$
begin
  create unique index if not exists profiles_phone_unique
    on public.profiles (phone) where phone is not null;
exception when unique_violation then
  raise notice 'Two or more accounts already share a phone number, so the unique rule was not added. '
               'Find them with: select phone, count(*) from public.profiles where phone is not null group by phone having count(*) > 1;';
end $$;

-- Log when a user changes their own phone (the number itself is not logged).
create or replace function public._nx_profiles_phone_log()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if new.phone is distinct from old.phone and auth.uid() = new.id then
    begin
      perform log_activity('account', 'profile_phone_updated', 'profile', new.id::text,
        jsonb_build_object('had_phone', old.phone is not null, 'has_phone', new.phone is not null),
        'passenger');
    exception when others then
      raise warning 'phone log: %', sqlerrm;
    end;
  end if;
  return null;
end $$;

drop trigger if exists nx_profiles_phone_log on public.profiles;
create trigger nx_profiles_phone_log
  after update of phone on public.profiles
  for each row execute function public._nx_profiles_phone_log();

notify pgrst, 'reload schema';
