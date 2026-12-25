-- Item 55: "Unpaid Fares" tile on admin User Details.
-- Read-only helper: how many of this student's fares (as a Passenger) are
-- overdue (unpaid 2 hours after the trip ended). Changes no data.
-- Safe to run again.

create or replace function public.admin_user_unpaid(p_user uuid)
returns int
language plpgsql stable security definer set search_path = public
as $$
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Admins only.', hint = 'nexride_user';
  end if;
  return (select count(*)::int from bookings b
          where b.passenger_id = p_user and b.payment_status::text = 'overdue');
end $$;

revoke all on function public.admin_user_unpaid(uuid) from public, anon;
grant execute on function public.admin_user_unpaid(uuid) to authenticated;

notify pgrst, 'reload schema';


-- ===========================================================================
-- Item 55a: Matric No. for the admin Users pages.
-- admin_user_matric(p_user): the student's profiles.matric_no. When it is
-- empty and the UPSI email starts with a Matric No. (e.g.
-- d20231077777@siswa.upsi.edu.my), it is filled from the email and saved,
-- unless another account already has that Matric No.
-- admin_user_matrics(p_ids): the saved Matric No. of several students
-- (Users list). Read only.
-- ===========================================================================
create or replace function public.admin_user_matric(p_user uuid)
returns text
language plpgsql security definer set search_path = public
as $$
declare
  v_m     text;
  v_email text;
  v_from  text;
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Admins only.', hint = 'nexride_user';
  end if;
  select nullif(btrim(matric_no), '') into v_m from profiles where id = p_user;
  if v_m is not null then
    return upper(v_m);
  end if;
  select email into v_email from auth.users where id = p_user;
  v_from := upper(split_part(coalesce(v_email, ''), '@', 1));
  if v_from !~ '^[A-Z][0-9]{6,12}$' then
    return null; -- the email does not start with a Matric No.
  end if;
  if exists (select 1 from profiles where upper(btrim(matric_no)) = v_from and id <> p_user) then
    return null; -- already used by another account
  end if;
  update profiles set matric_no = v_from where id = p_user;
  perform log_activity('account', 'Matric No. filled from UPSI email: ' || v_from,
                       'user', p_user::text, jsonb_build_object('matric_no', v_from));
  return v_from;
end $$;

revoke all on function public.admin_user_matric(uuid) from public, anon;
grant execute on function public.admin_user_matric(uuid) to authenticated;

create or replace function public.admin_user_matrics(p_ids uuid[])
returns table (id uuid, matric_no text)
language plpgsql stable security definer set search_path = public
as $$
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Admins only.', hint = 'nexride_user';
  end if;
  return query
  select p.id, upper(btrim(p.matric_no))
  from profiles p
  where p.id = any(p_ids) and btrim(coalesce(p.matric_no, '')) <> '';
end $$;

revoke all on function public.admin_user_matrics(uuid[]) from public, anon;
grant execute on function public.admin_user_matrics(uuid[]) to authenticated;

notify pgrst, 'reload schema';
