-- =====================================================================
-- NexRide · Admin ride record (for the SOS alert page in the web console)
-- PROPOSAL: review before running in the Supabase SQL editor.
--
-- Read-only. Returns who rode with whom on one ride: date, start time,
-- pickup, destination, driver, car and every accepted rider, with the
-- UPSI email (for the matric number) and phone.
-- Admin only. It never changes data, so admins can read ride records
-- but cannot edit them through this function.
-- No new tables or columns.
-- =====================================================================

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

-- ---------------------------------------------------------------------
-- Check (read only): admins must NOT have UPDATE/DELETE policies on the
-- ride tables. Run this and make sure no row mentions 'admin' for
-- UPDATE or DELETE on rides / bookings.
-- ---------------------------------------------------------------------
-- select tablename, policyname, cmd, qual
-- from pg_policies
-- where tablename in ('rides', 'bookings') and cmd in ('UPDATE', 'DELETE');
