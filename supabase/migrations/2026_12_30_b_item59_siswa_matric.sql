-- ===========================================================================
-- Item 59 – Siswa email only, Matric No. = part before "@" (no format check)
--
-- Every student signs up with a UPSI siswa email (…@siswa.upsi.edu.my).
-- The Matric No. is the part of the email before "@", saved uppercased as-is.
-- The "Enter a valid Matric No., e.g. D20231077777." check is removed.
-- Staff / admin emails (@upsi.edu.my) don't need a Matric No.
-- Corrections to Matric No. or Email are made by NexRide Admin in Supabase.
--
-- Run after 2026_12_30_a. Safe to run again.
-- ===========================================================================

-- The Matric No. of a siswa email (part before "@", uppercased), else null.
create or replace function public.nx_matric_from_email(p_email text)
returns text
language sql immutable
as $$
  select case
    when lower(btrim(coalesce(p_email, ''))) like '%@siswa.upsi.edu.my'
      then upper(split_part(btrim(p_email), '@', 1))
  end
$$;

-- Saves the signed-in student's Matric No. from their own email. p_matric is
-- ignored except for old app versions: the email decides. No format check.
create or replace function public.set_my_matric(p_matric text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_email text;
  v_m     text;
begin
  if auth.uid() is null then
    raise exception using message = 'Please sign in again.', hint = 'nexride_user';
  end if;
  select email into v_email from auth.users where id = auth.uid();
  v_m := nx_matric_from_email(v_email);
  if coalesce(v_m, '') = '' then
    -- Staff / admin or another email: nothing to save, never an error.
    return jsonb_build_object('matric_no', null);
  end if;
  if exists (select 1 from profiles where id = auth.uid() and btrim(coalesce(matric_no, '')) <> '') then
    -- Already saved; only Admin changes it.
    return jsonb_build_object('matric_no', (select upper(btrim(matric_no)) from profiles where id = auth.uid()));
  end if;
  if exists (select 1 from profiles where upper(btrim(matric_no)) = v_m and id <> auth.uid()) then
    raise exception using message = 'This Matric No. is already registered. Ask NexRide Admin for help.', hint = 'nexride_user';
  end if;
  update profiles set matric_no = v_m where id = auth.uid();
  perform log_activity('account', 'Matric No. saved from siswa email: ' || v_m, 'profile', auth.uid()::text, null, 'passenger');
  return jsonb_build_object('matric_no', v_m);
end $$;
revoke all on function public.set_my_matric(text) from public, anon;
grant execute on function public.set_my_matric(text) to authenticated;

-- Admin web (Users): fill a missing Matric No. from the siswa email.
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
  v_from := nx_matric_from_email(v_email);
  if coalesce(v_from, '') = '' then
    return null; -- not a siswa email (e.g. staff)
  end if;
  if exists (select 1 from profiles where upper(btrim(matric_no)) = v_from and id <> p_user) then
    return null; -- already used by another account
  end if;
  update profiles set matric_no = v_from where id = p_user;
  perform log_activity('account', 'Matric No. filled from siswa email: ' || v_from,
                       'user', p_user::text, jsonb_build_object('matric_no', v_from));
  return v_from;
end $$;
revoke all on function public.admin_user_matric(uuid) from public, anon;
grant execute on function public.admin_user_matric(uuid) to authenticated;

-- One-time: every siswa student without a Matric No. gets it from the email
-- (skipped when another account already has that Matric No.).
update public.profiles p
set matric_no = upper(split_part(u.email, '@', 1))
from auth.users u
where u.id = p.id
  and btrim(coalesce(p.matric_no, '')) = ''
  and lower(u.email) like '%@siswa.upsi.edu.my'
  and not exists (select 1 from public.profiles q
                  where q.id <> p.id and upper(btrim(q.matric_no)) = upper(split_part(u.email, '@', 1)));

notify pgrst, 'reload schema';
