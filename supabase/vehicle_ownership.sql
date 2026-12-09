-- Driver verification: proof of vehicle ownership (geran / MyJPJ) and,
-- when the car belongs to a family member, the owner's name and phone so
-- the admin can confirm with them.
--
-- Run this once in Supabase: Dashboard -> SQL Editor -> New query -> paste -> Run.
-- Safe to run again.

-- 1) New columns on driver_verifications ------------------------------------
alter table public.driver_verifications
  add column if not exists vehicle_doc_path text,      -- geran / MyJPJ photo (private bucket)
  add column if not exists owner_relation  text not null default 'self',
  add column if not exists owner_name      text,       -- as written on the geran
  add column if not exists owner_phone     text;       -- for the admin to call / WhatsApp

alter table public.driver_verifications
  drop constraint if exists driver_verifications_owner_relation_check;
alter table public.driver_verifications
  add constraint driver_verifications_owner_relation_check
  check (owner_relation in ('self', 'father', 'mother', 'family'));

-- 2) Admin-only read of the ownership details --------------------------------
create or replace function public.admin_get_vehicle_ownership(p_id uuid)
returns table (
  vehicle_doc_path text,
  owner_relation   text,
  owner_name       text,
  owner_phone      text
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
    select dv.vehicle_doc_path, dv.owner_relation, dv.owner_name, dv.owner_phone
    from driver_verifications dv
    where dv.id = p_id;
end;
$$;

revoke all on function public.admin_get_vehicle_ownership(uuid) from public, anon;
grant execute on function public.admin_get_vehicle_ownership(uuid) to authenticated;
