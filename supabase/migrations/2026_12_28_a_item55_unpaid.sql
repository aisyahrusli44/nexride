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
