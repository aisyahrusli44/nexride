-- ===========================================================================
-- Item 66 – SOS: NexRide Admin only, over the internet. No SMS.
-- Safe to run again.
--   · start_sos: a new SOS after "I'm Safe" starts a fresh alert.
--     (The admin bell + push to admin accounts come from the existing
--     admin_notify_sos / push_admin triggers on insert.)
--   · end_sos ("I'm Safe"): the alert shows "Passenger Marked Safe" and stays
--     open until an admin writes a note and marks it handled.
--   · admin_list_sos: also returns safe_at + live location.
-- ===========================================================================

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

  select id, share_token into v_id, v_token from sos_alerts
  where user_id = auth.uid() and coalesce(status, 'active') = 'active'
    and safe_at is null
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
  values (v_id, 'admin', 'sent', 'NexRide Admin notified over the internet (web + push)');

  begin
    perform log_activity('sos', 'SOS alert started', 'sos_alert', v_id::text,
                         jsonb_build_object('ride_id', p_ride, 'channel', 'admin'));
  exception when others then null;
  end;

  return jsonb_build_object(
    'id', v_id, 'token', v_token,
    'link', 'https://nexride-admin.web.app/sos/' || v_token,
    'message', v_msg,
    'summary', nx_sos_summary(v_id),
    'contact', jsonb_build_object('name', c.name, 'relationship', c.relationship,
                                  'phone', c.phone));
end $$;

revoke all on function public.start_sos(uuid, double precision, double precision) from public, anon;
grant execute on function public.start_sos(uuid, double precision, double precision) to authenticated;

create or replace function public.end_sos(p_sos uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_name text := coalesce((select full_name from profiles where id = auth.uid()), 'The Passenger');
begin
  update sos_alerts
  set safe_at = coalesce(safe_at, now())
  where id = p_sos and user_id = auth.uid();
  if not found then
    raise exception using message = 'This alert could not be found.', hint = 'nexride_user';
  end if;

  insert into sos_deliveries (sos_id, channel, status, detail, kind)
  values (p_sos, 'admin', 'sent', 'Passenger Marked Safe', 'safe');

  begin
    insert into admin_notifications (type, title, body, link, urgent)
    values ('sos', 'Passenger Marked Safe · ' || v_name,
            v_name || ' tapped I''m Safe. Write a note and Mark as Handled.',
            '/sos/' || p_sos::text, false);
  exception when others then
    raise warning 'safe admin notification failed: %', sqlerrm;
  end;
  begin
    perform log_activity('sos', 'Passenger Marked Safe: ' || v_name, 'sos_alert', p_sos::text, '{}'::jsonb);
  exception when others then null;
  end;

  return jsonb_build_object('message', 'Passenger Marked Safe');
end $$;
revoke all on function public.end_sos(uuid) from public, anon;
grant execute on function public.end_sos(uuid) to authenticated;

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
      s.safe_at,
      s.lat,
      s.lng,
      s.live_lat,
      s.live_lng,
      s.live_at,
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
