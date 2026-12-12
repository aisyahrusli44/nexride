-- =====================================================================
-- NexRide · 12 Dec 2026 · Items 26 (report panel) and 29 (Smart Demand)
-- Paste the whole file into the Supabase SQL Editor and press Run.
-- Safe to run more than once. No new tables or columns.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 0. (Read only) the OLD Smart Demand function, to see what it did:
--    select pg_get_functiondef('public.demand_today'::regproc);
-- ---------------------------------------------------------------------


-- ---------------------------------------------------------------------
-- 1. Item 29: Smart Demand = COUNT of OPEN ride requests for TODAY,
--    per route (pickup, destination) and 2-hour slot. No seats, no
--    division. Levels in the app: 1–2 Low, 3–5 Moderate, 6+ High.
--    Slots start on odd hours: 7–9, 9–11, 11–1, 1–3, 3–5, 5–7, 7–9.
--    The old function is dropped so nothing can call it any more.
-- ---------------------------------------------------------------------
drop function if exists public.demand_today();

drop function if exists public.demand_requests_today();

create function public.demand_requests_today()
returns table (
  location_id    text,
  place          text,
  location_code  text,
  campus         text,
  destination_id text,
  destination    text,
  slot           integer,
  requests       integer
)
language sql
stable
security definer
set search_path = public
as $$
  with rq as (
    select
      r.pickup_location_id,
      r.destination_location_id,
      extract(hour from r.departure_time)::int as h
    from ride_requests r
    where r.status = 'open'
      and r.travel_date = (now() at time zone 'Asia/Kuala_Lumpur')::date
  )
  select
    p.id::text,
    p.location_name::text,
    p.location_code::text,
    p.campus::text,
    d.id::text,
    d.location_name::text,
    case when rq.h % 2 = 1 then rq.h else greatest(rq.h - 1, 1) end,
    count(*)::int
  from rq
  join campus_locations p on p.id = rq.pickup_location_id
  left join campus_locations d on d.id = rq.destination_location_id
  group by 1, 2, 3, 4, 5, 6, 7
  order by 8 desc, 7;
$$;

revoke all on function public.demand_requests_today() from public, anon;
grant execute on function public.demand_requests_today() to authenticated;


-- ---------------------------------------------------------------------
-- 2. Item 26: extra facts for the web report panel.
--    passengers = accepted/completed bookings on the reported ride.
--    rides      = rides the reported user drove (completed) plus rides
--                 they took as a passenger (completed rides).
-- ---------------------------------------------------------------------
create or replace function public.admin_report_extra(p_report_id uuid)
returns json
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_ride uuid;
  v_user uuid;
  v_passengers int;
  v_rides int;
begin
  if not exists (
    select 1 from public.profiles where id = auth.uid() and role = 'admin'
  ) then
    raise exception 'Admins only';
  end if;

  select rp.ride_id, rp.reported_user_id
    into v_ride, v_user
  from reports rp
  where rp.id = p_report_id;

  if v_ride is not null then
    select count(*)::int into v_passengers
    from bookings b
    where b.ride_id = v_ride
      and b.status::text in ('accepted', 'completed');
  end if;

  if v_user is not null then
    select
      (select count(*) from rides r
        where r.driver_id = v_user and r.status::text = 'completed')
      +
      (select count(*) from bookings b
        join rides r on r.id = b.ride_id
        where b.passenger_id = v_user
          and b.status::text in ('accepted', 'completed')
          and r.status::text = 'completed')
      into v_rides;
  end if;

  return json_build_object('passengers', v_passengers, 'rides', v_rides);
end;
$$;

revoke all on function public.admin_report_extra(uuid) from public, anon;
grant execute on function public.admin_report_extra(uuid) to authenticated;


-- ---------------------------------------------------------------------
-- 3. Item 26: the admin's optional note, sent as a notification with
--    the decision (no new column: the note is not stored on the report).
--    Warn / Suspend -> the reported user. Dismiss -> the reporter.
-- ---------------------------------------------------------------------
create or replace function public.admin_report_note(
  p_report_id uuid, p_action text, p_note text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_to uuid;
  v_title text;
  v_note text := nullif(trim(coalesce(p_note, '')), '');
begin
  if not exists (
    select 1 from public.profiles where id = auth.uid() and role = 'admin'
  ) then
    raise exception 'Admins only';
  end if;
  if v_note is null then
    return;
  end if;

  select case when p_action = 'dismissed' then rp.reporter_id
              else rp.reported_user_id end
    into v_to
  from reports rp
  where rp.id = p_report_id;

  if v_to is null then
    return;
  end if;

  v_title := case p_action
    when 'warned' then 'Note with your warning'
    when 'suspended' then 'Note with your suspension'
    else 'Note about your report'
  end;

  begin
    insert into notifications (user_id, title, message, type)
    values (v_to, v_title, left(v_note, 300), 'report');
  exception when check_violation or invalid_text_representation then
    insert into notifications (user_id, title, message)
    values (v_to, v_title, left(v_note, 300));
  end;
end;
$$;

revoke all on function public.admin_report_note(uuid, text, text) from public, anon;
grant execute on function public.admin_report_note(uuid, text, text) to authenticated;


-- ---------------------------------------------------------------------
-- Check:
--   select * from public.demand_requests_today();
--   select pg_get_functiondef('public.demand_today'::regproc);  -- error = dropped
-- ---------------------------------------------------------------------
