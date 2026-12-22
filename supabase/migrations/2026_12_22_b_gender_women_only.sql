-- ===========================================================================
-- NexRide, item 43: gender required + locked, Women-only rides on the server
--
--   0. Checks (stops with a clear message instead of failing halfway)
--   1. Helpers: nx_my_gender(), nx_is_admin_user()
--   2. Gender is set once by the student, then locked (only an admin can
--      change it)
--   3. Women-only rides are only visible to Female students (plus the
--      driver, anyone who already booked it, and admins). A RESTRICTIVE
--      policy, so it applies on top of every existing rides policy: search,
--      results, search by destination, smart matching, ride details and
--      links all read the rides table and are all filtered.
--   4. Only verified Female drivers can make a ride Women Passengers Only
--   5. Only Female passengers can book a Women-only ride
--
-- No new table or column (uses profiles.gender, profiles.gender_locked,
-- profiles.is_verified_driver, profiles.role, rides.women_only).
-- Run once in the SQL Editor. Safe to run again.
-- ===========================================================================


-- ===========================================================================
-- 0. Checks
-- ===========================================================================
do $$
declare
  v_missing text[] := '{}';
  c record;
begin
  for c in
    select * from (values
      ('profiles', 'gender'), ('profiles', 'gender_locked'),
      ('profiles', 'is_verified_driver'), ('profiles', 'role'),
      ('rides', 'women_only'), ('rides', 'driver_id'),
      ('bookings', 'ride_id'), ('bookings', 'passenger_id')
    ) as t(tbl, col)
  loop
    if not exists (
      select 1 from information_schema.columns
      where table_schema = 'public' and table_name = c.tbl and column_name = c.col
    ) then
      v_missing := v_missing || (c.tbl || '.' || c.col);
    end if;
  end loop;
  if array_length(v_missing, 1) > 0 then
    raise exception 'Missing columns: %. Nothing was changed.', array_to_string(v_missing, ', ');
  end if;

  if not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'nx_is_passenger_of'
  ) then
    raise exception 'Run 2026_12_11_fixes.sql first (nx_is_passenger_of is missing).';
  end if;

  if not (select relrowsecurity from pg_class where oid = 'public.rides'::regclass) then
    raise exception 'Row level security is off on public.rides, so Women-only rides cannot be hidden. '
      'Turn RLS on for rides (with its normal policies) first.';
  end if;
end $$;


-- ===========================================================================
-- 1. Helpers (security definer: they read profiles without RLS loops)
-- ===========================================================================
create or replace function public.nx_my_gender()
returns text
language sql stable security definer set search_path = public
as $$
  select lower(btrim(p.gender::text)) from profiles p where p.id = auth.uid();
$$;
grant execute on function public.nx_my_gender() to authenticated;

create or replace function public.nx_is_admin_user()
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (select 1 from profiles p where p.id = auth.uid() and p.role::text = 'admin');
$$;
grant execute on function public.nx_is_admin_user() to authenticated;


-- ===========================================================================
-- 2. Gender: set once, then locked
--    - empty → 'female' or 'male': allowed (and gender_locked becomes true)
--    - already saved → any change is refused, unless an admin does it
--    - the SQL Editor / server (no signed-in user) can always change it
-- ===========================================================================
create or replace function public.nx_profiles_gender_lock()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_old text := lower(btrim(coalesce(old.gender::text, '')));
  v_new text := lower(btrim(coalesce(new.gender::text, '')));
begin
  if auth.uid() is null or public.nx_is_admin_user() then
    return new;   -- server or admin
  end if;

  if v_old = '' then
    if v_new = '' then
      return new;
    end if;
    if v_new not in ('female', 'male') then
      raise exception 'Please choose Female or Male.';
    end if;
    new.gender_locked := true;
    return new;
  end if;

  if v_new is distinct from v_old then
    raise exception 'Your Gender can''t be changed after saving. Contact the NexRide admin.';
  end if;
  new.gender_locked := true;   -- can't be unlocked by the student
  return new;
end;
$$;

drop trigger if exists nx_profiles_gender_lock on public.profiles;
create trigger nx_profiles_gender_lock
  before update of gender, gender_locked on public.profiles
  for each row execute function public.nx_profiles_gender_lock();


-- ===========================================================================
-- 3. Women-only rides: hidden from everyone who isn't Female
-- ===========================================================================
drop policy if exists "nexride women-only rides for female students" on public.rides;
create policy "nexride women-only rides for female students" on public.rides
  as restrictive
  for select
  to public
  using (
    coalesce(women_only, false) = false
    or driver_id = auth.uid()
    or public.nx_my_gender() = 'female'
    or public.nx_is_passenger_of(id)
    or public.nx_is_admin_user()
  );


-- ===========================================================================
-- 4. Only verified Female drivers can offer Women Passengers Only
-- ===========================================================================
create or replace function public.nx_rides_women_only_check()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if coalesce(new.women_only, false)
     and (tg_op = 'INSERT' or coalesce(old.women_only, false) = false) then
    if not exists (
      select 1 from profiles p
      where p.id = new.driver_id
        and lower(btrim(coalesce(p.gender::text, ''))) = 'female'
        and coalesce(p.is_verified_driver, false)
    ) then
      raise exception 'Only verified Female drivers can offer Women Passengers Only rides.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists nx_rides_women_only_check on public.rides;
create trigger nx_rides_women_only_check
  before insert or update of women_only on public.rides
  for each row execute function public.nx_rides_women_only_check();


-- ===========================================================================
-- 5. Only Female passengers can book a Women-only ride
-- ===========================================================================
create or replace function public.nx_bookings_women_only_check()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if exists (select 1 from rides r where r.id = new.ride_id and coalesce(r.women_only, false))
     and not exists (
       select 1 from profiles p
       where p.id = new.passenger_id
         and lower(btrim(coalesce(p.gender::text, ''))) = 'female'
     ) then
    raise exception 'This ride is for Female passengers only.';
  end if;
  return new;
end;
$$;

drop trigger if exists nx_bookings_women_only_check on public.bookings;
create trigger nx_bookings_women_only_check
  before insert or update of ride_id, passenger_id on public.bookings
  for each row execute function public.nx_bookings_women_only_check();


notify pgrst, 'reload schema';


-- ===========================================================================
-- How to check
-- ===========================================================================
-- Policy and triggers are there:
--   select policyname, permissive from pg_policies where tablename = 'rides';
--     → "nexride women-only rides for female students" | RESTRICTIVE
--   select tgname from pg_trigger
--   where tgname in ('nx_profiles_gender_lock', 'nx_rides_women_only_check',
--                    'nx_bookings_women_only_check');
--
-- Students with no gender yet (they will see "Complete Your Profile"):
--   select id, full_name from public.profiles
--   where coalesce(btrim(gender::text), '') = '' and role::text <> 'admin';
--
-- Admin fixing a wrong gender (SQL Editor is allowed):
--   update public.profiles set gender = 'female' where id = '<user uuid>';
