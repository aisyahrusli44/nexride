-- ===========================================================================
-- NexRide, 12 Dec 2026 — PART A. Run this file FIRST, then
-- 2026_12_12_b_expire_job.sql. Safe to run again.
--
--   0. Look first (read-only): current status rules
--   1. Face photo for drivers (item 20)  -> 1 new column + 2 functions
--   2. cancel_reason on rides and bookings (item 21) -> 2 new columns
--   3. Allow status 'expired' on rides, bookings, ride_requests (item 21)
-- ===========================================================================


-- ===========================================================================
-- 0. Look first (read-only). Run these alone to see what you have now.
-- ===========================================================================

-- 0a. Check constraints on status columns:
-- select conrelid::regclass as table_name, conname, pg_get_constraintdef(oid)
-- from pg_constraint
-- where contype = 'c'
--   and conrelid in ('public.rides'::regclass, 'public.bookings'::regclass,
--                    'public.ride_requests'::regclass)
--   and pg_get_constraintdef(oid) ilike '%status%';

-- 0b. Column types (an enum shows USER-DEFINED + its name):
-- select table_name, column_name, data_type, udt_name
-- from information_schema.columns
-- where table_schema = 'public' and column_name in ('status', 'departure_time',
--   'travel_date') and table_name in ('rides', 'bookings', 'ride_requests');

-- 0c. Status values actually used:
-- select 'rides' t, status, count(*) from public.rides group by 2
-- union all select 'bookings', status, count(*) from public.bookings group by 2
-- union all select 'ride_requests', status, count(*) from public.ride_requests group by 2
-- order by 1, 2;

-- 0d. Triggers on these tables (a trigger that notifies on 'cancelled'
--     may also fire when the job cancels a booking):
-- select event_object_table, trigger_name, action_timing, event_manipulation
-- from information_schema.triggers
-- where event_object_table in ('rides', 'bookings', 'ride_requests');


-- ===========================================================================
-- 1. Face photo (item 20)
-- ===========================================================================

-- New column (you asked for it): the driver's face photo (Cloudinary URL).
alter table public.driver_verifications
  add column if not exists face_photo_url text;

-- An existing verified driver adds a face photo. Only touches the profile
-- photo and the face photo of their latest approved request (they can't
-- change anything else on the request).
create or replace function public.set_my_face_photo(p_url text)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Please sign in.';
  end if;
  if p_url is null or p_url !~ '^https://res\.cloudinary\.com/' then
    raise exception 'Upload the photo again.';
  end if;

  update profiles set avatar_url = p_url where id = auth.uid();

  update driver_verifications set face_photo_url = p_url
  where id = (
    select id from driver_verifications
    where user_id = auth.uid() and status = 'approved'
    order by created_at desc
    limit 1
  );
end;
$$;

revoke all on function public.set_my_face_photo(text) from public, anon;
grant execute on function public.set_my_face_photo(text) to authenticated;

-- Admins (web + mobile) read the face photo of a request.
create or replace function public.admin_get_face_photo(p_id uuid)
returns text
language plpgsql stable security definer set search_path = public
as $$
begin
  if not exists (select 1 from profiles where id = auth.uid() and role = 'admin') then
    raise exception 'Admins only.';
  end if;
  return (select face_photo_url from driver_verifications where id = p_id);
end;
$$;

revoke all on function public.admin_get_face_photo(uuid) from public, anon;
grant execute on function public.admin_get_face_photo(uuid) to authenticated;


-- ===========================================================================
-- 2. cancel_reason (item 21). New columns (you asked for them).
--    rides.cancel_reason    = 'auto_not_started' when the job cancels a ride
--    bookings.cancel_reason = 'driver_no_response' (expired request) or
--                             'auto_ride_not_started'
-- ===========================================================================
alter table public.rides    add column if not exists cancel_reason text;
alter table public.bookings add column if not exists cancel_reason text;


-- ===========================================================================
-- 3. Allow status 'expired'
--    - text column with a CHECK (status = ANY (ARRAY[...])): 'expired' is
--      added to that list
--    - enum column: 'expired' is added to the enum
--    - no rule at all: nothing to do
-- ===========================================================================
do $$
declare
  t text;
  c record;
  def text;
  enum_name text;
begin
  foreach t in array array['rides', 'bookings', 'ride_requests'] loop
    -- Enum?
    select udt_name into enum_name
    from information_schema.columns
    where table_schema = 'public' and table_name = t and column_name = 'status'
      and data_type = 'USER-DEFINED';
    if enum_name is not null then
      execute format('alter type public.%I add value if not exists %L', enum_name, 'expired');
      raise notice '%: added expired to enum %', t, enum_name;
      continue;
    end if;

    -- CHECK constraints that list the status values.
    for c in
      select conname, pg_get_constraintdef(oid) as d
      from pg_constraint
      where contype = 'c'
        and conrelid = format('public.%I', t)::regclass
        and pg_get_constraintdef(oid) ilike '%status%'
        and pg_get_constraintdef(oid) ilike '%ARRAY[%'
    loop
      if c.d ilike '%''expired''%' then
        raise notice '%: % already allows expired', t, c.conname;
        continue;
      end if;
      def := regexp_replace(c.d, 'ARRAY\[', 'ARRAY[''expired''::text, ');
      execute format('alter table public.%I drop constraint %I', t, c.conname);
      execute format('alter table public.%I add constraint %I %s', t, c.conname, def);
      raise notice '%: % is now %', t, c.conname, def;
    end loop;
  end loop;
end $$;

notify pgrst, 'reload schema';
