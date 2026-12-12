-- NexRide updates, 9 December 2026.
-- Paste into Supabase Dashboard -> SQL Editor -> Run. Safe to run again.
--
-- C2. Driver verification: who owns the car (no permission letter).
-- D1. eco_level(): the Eco badge level of any driver.

-- ===========================================================================
-- C2. driver_verifications.vehicle_owner
-- ===========================================================================
alter table public.driver_verifications
  add column if not exists vehicle_owner text;

alter table public.driver_verifications
  drop constraint if exists driver_verifications_vehicle_owner_check;
alter table public.driver_verifications
  add constraint driver_verifications_vehicle_owner_check
  check (
    vehicle_owner is null
    or vehicle_owner in ('self', 'parent', 'sibling', 'other_family')
  );

-- Older requests: fill vehicle_owner from the older owner_relation column.
update public.driver_verifications
set vehicle_owner = case owner_relation
  when 'self' then 'self'
  when 'father' then 'parent'
  when 'mother' then 'parent'
  else 'other_family'
end
where vehicle_owner is null
  and owner_relation is not null;

-- Admins read the owner with the ownership details of each request
-- (web and mobile admin call this for the request being reviewed).
-- The return columns change, so the function is dropped and created again.
drop function if exists public.admin_get_vehicle_ownership(uuid);

create function public.admin_get_vehicle_ownership(p_id uuid)
returns table (
  vehicle_doc_path text,
  owner_relation   text,
  owner_name       text,
  owner_phone      text,
  vehicle_owner    text
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not exists (
    select 1 from profiles where id = auth.uid() and role = 'admin'
  ) then
    raise exception 'Admins only';
  end if;

  return query
    select dv.vehicle_doc_path, dv.owner_relation, dv.owner_name,
           dv.owner_phone, dv.vehicle_owner
    from driver_verifications dv
    where dv.id = p_id;
end;
$$;

revoke all on function public.admin_get_vehicle_ownership(uuid) from public, anon;
grant execute on function public.admin_get_vehicle_ownership(uuid) to authenticated;

-- ===========================================================================
-- D1. eco_level(driver): 0 = none, 1 = Eco Starter, 2 = Eco Advocate,
--     3 = Eco Champion.
-- Same rule as lib/features/sustainability/services/eco_service.dart:
-- each completed trip scores 1 / (people in the car, driver included);
-- a level needs enough trips and an average score of at most 1 / people:
--   Starter  : 3+ trips,  average <= 1/2 (2+ people)
--   Advocate : 10+ trips, average <= 1/3 (3+ people)
--   Champion : 20+ trips, average <= 1/4 (4+ people)
-- ===========================================================================
create or replace function public.eco_level(p_driver uuid)
returns integer
language sql
stable
security definer
set search_path = public
as $$
  with s as (
    select
      count(*)::integer as trips,
      coalesce(sum(
        1.0 / (1 + (
          select count(*)
          from bookings b
          where b.ride_id = r.id
            and b.status = 'accepted'
        ))
      ), 0)::double precision as score_sum
    from rides r
    where r.driver_id = p_driver
      and r.status = 'completed'
  )
  select case
    when trips >= 20 and score_sum / trips <= 1.0 / 4 + 1e-6 then 3
    when trips >= 10 and score_sum / trips <= 1.0 / 3 + 1e-6 then 2
    when trips >= 3  and score_sum / trips <= 1.0 / 2 + 1e-6 then 1
    else 0
  end
  from s;
$$;

revoke all on function public.eco_level(uuid) from public, anon;
grant execute on function public.eco_level(uuid) to authenticated;
