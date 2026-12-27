-- ===========================================================================
-- Item 60 – Emergency Contact relationship on the SOS record
-- admin_list_sos (mobile admin + web admin SOS lists) now also returns
-- contact_relationship, and takes the contact from emergency_contacts first.
-- Nothing else changes. Safe to run again.
-- ===========================================================================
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
      coalesce(nullif(btrim(e.name), ''), st.emergency_contact_name)   as contact_name,
      coalesce(nullif(btrim(e.phone), ''), st.emergency_contact_phone) as contact_phone,
      nullif(btrim(e.relationship), '')                                 as contact_relationship,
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
    left join public.profiles st          on st.id = s.user_id
    left join public.emergency_contacts e on e.user_id = s.user_id
    left join public.rides r              on r.id = s.ride_id
    left join public.profiles d           on d.id = r.driver_id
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

notify pgrst, 'reload schema';
