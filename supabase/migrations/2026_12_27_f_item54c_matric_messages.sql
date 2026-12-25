-- ===========================================================================
-- Item 54c · Matric No. is entered only at Register. Google Sign In fills it
-- from the UPSI email (part before "@", uppercased) with the same checks.
-- This only changes the two red messages of set_my_matric(). Safe to run again.
-- ===========================================================================
create or replace function public.set_my_matric(p_matric text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_m     text := upper(regexp_replace(coalesce(p_matric, ''), '\s', '', 'g'));
  v_email text;
  v_from  text;
begin
  if auth.uid() is null then
    raise exception using message = 'Please sign in again.', hint = 'nexride_user';
  end if;
  if v_m !~ '^[A-Z][0-9]{6,12}$' then
    raise exception using message = 'Enter a valid Matric No., e.g. D20231077777.', hint = 'nexride_user';
  end if;
  select email into v_email from auth.users where id = auth.uid();
  v_from := upper(split_part(coalesce(v_email, ''), '@', 1));
  if v_from <> v_m then
    raise exception using message = 'Matric No. must match your UPSI email.', hint = 'nexride_user';
  end if;
  if exists (select 1 from profiles where upper(btrim(matric_no)) = v_m and id <> auth.uid()) then
    raise exception using message = 'This Matric No. is already registered.', hint = 'nexride_user';
  end if;
  if exists (select 1 from profiles where id = auth.uid() and btrim(coalesce(matric_no, '')) <> ''
             and upper(btrim(matric_no)) <> v_m) and not nx_is_admin_user() then
    raise exception using message = 'Your Matric No. is already saved. Ask NexRide Admin to change it.', hint = 'nexride_user';
  end if;
  update profiles set matric_no = v_m where id = auth.uid();
  perform log_activity('account', 'Saved Matric No. ' || v_m, 'profile', auth.uid()::text, null, 'passenger');
  return jsonb_build_object('matric_no', v_m);
end $$;
revoke all on function public.set_my_matric(text) from public, anon;
grant execute on function public.set_my_matric(text) to authenticated;

notify pgrst, 'reload schema';
