-- =====================================================================
-- NexRide · 11 Dec 2026 · SOS functions for the admin console
-- Paste the whole file into the Supabase SQL Editor and press Run.
-- Safe to run more than once. No new tables or columns.
--
-- The admin website (SOS alerts page, SOS detail page and the red SOS
-- banner on the Dashboard) calls three functions that were never created
-- in the database:
--   admin_list_sos(p_status)        -> list of active / handled alerts
--   admin_handle_sos(p_id, p_note)  -> "Mark as handled"
--   admin_ride_record(p_ride_id)    -> who rode with whom on that ride
-- All three check that the caller is an admin.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. List SOS alerts (p_status = 'active' or 'handled'), newest first
-- ---------------------------------------------------------------------
create or replace function public.admin_list_sos(p_status text default 'active')
returns json
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  result json;
begin
  if not exists (
    select 1 from public.profiles where id = auth.uid() and role = 'admin'
  ) then
    raise exception 'Admins only';
  end if;

  select coalesce(json_agg(x order by x.created_at desc), '[]'::json)
  into result
  from (
    select
      s.id,
      coalesce(s.status, 'active')   as status,
      s.created_at,
      s.handled_at,
      s.admin_note,
      s.lat,
      s.lng,
      s.ride_id,
      st.id                          as student_id,
      st.full_name                   as student_name,
      st.phone                       as student_phone,
      st.emergency_contact_name      as contact_name,
      st.emergency_contact_phone     as contact_phone,
      r.pickup_location              as pickup,
      r.destination,
      r.driver_id,
      d.full_name                    as driver_name,
      d.phone                        as driver_phone,
      (
        select json_build_object(
          'model', v.vehicle_model, 'colour', v.color,
          'plate', v.registration_number)
        from public.vehicles v
        where v.id = r.vehicle_id
      )                              as vehicle
    from public.sos_alerts s
    left join public.profiles st on st.id = s.user_id
    left join public.rides r     on r.id = s.ride_id
    left join public.profiles d  on d.id = r.driver_id
    where case
            when coalesce(p_status, 'active') = 'handled'
              then s.status = 'handled'
            else coalesce(s.status, 'active') <> 'handled'
          end
    limit 200
  ) x;

  return result;
end;
$$;

revoke all on function public.admin_list_sos(text) from public, anon;
grant execute on function public.admin_list_sos(text) to authenticated;


-- ---------------------------------------------------------------------
-- 2. Mark one SOS alert as handled, with the admin's note
-- ---------------------------------------------------------------------
create or replace function public.admin_handle_sos(p_id uuid, p_note text default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (
    select 1 from public.profiles where id = auth.uid() and role = 'admin'
  ) then
    raise exception 'Admins only';
  end if;

  update public.sos_alerts
  set status     = 'handled',
      handled_at = now(),
      handled_by = auth.uid(),
      admin_note = nullif(trim(coalesce(p_note, '')), '')
  where id = p_id;

  if not found then
    raise exception 'SOS alert not found';
  end if;
end;
$$;

revoke all on function public.admin_handle_sos(uuid, text) from public, anon;
grant execute on function public.admin_handle_sos(uuid, text) to authenticated;


-- ---------------------------------------------------------------------
-- 3. Ride record for the SOS detail page (same as supabase/admin_ride_record.sql)
--    Read only: date, start time, pickup, destination, driver, car, riders.
-- ---------------------------------------------------------------------
create or replace function public.admin_ride_record(p_ride_id uuid)
returns json
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  result json;
begin
  if not exists (
    select 1 from public.profiles where id = auth.uid() and role = 'admin'
  ) then
    raise exception 'Admins only';
  end if;

  select json_build_object(
    'id',             r.id,
    'pickup',         r.pickup_location,
    'destination',    r.destination,
    'departure_time', r.departure_time,
    'started_at',     r.started_at,
    'completed_at',   r.completed_at,
    'driver', (
      select json_build_object(
        'id', p.id, 'full_name', p.full_name, 'phone', p.phone,
        'email', u.email, 'is_verified_driver', p.is_verified_driver)
      from public.profiles p
      left join auth.users u on u.id = p.id
      where p.id = r.driver_id
    ),
    'vehicle', (
      select json_build_object(
        'model', v.vehicle_model, 'colour', v.color,
        'plate', v.registration_number)
      from public.vehicles v
      where v.id = r.vehicle_id
    ),
    'riders', coalesce((
      select json_agg(json_build_object(
        'id', p.id, 'full_name', p.full_name, 'phone', p.phone,
        'email', u.email, 'status', b.status) order by b.created_at)
      from public.bookings b
      join public.profiles p on p.id = b.passenger_id
      left join auth.users u on u.id = p.id
      where b.ride_id = r.id
        and b.status in ('accepted', 'confirmed', 'completed')
    ), '[]'::json)
  )
  into result
  from public.rides r
  where r.id = p_ride_id;

  return result;
end;
$$;

revoke all on function public.admin_ride_record(uuid) from public, anon;
grant execute on function public.admin_ride_record(uuid) to authenticated;


-- Make the API see the new functions straight away.
notify pgrst, 'reload schema';
