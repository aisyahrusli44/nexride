-- ===========================================================================
-- NexRide, item 52 · Part 6: ADMIN USERS + PENALTIES + ECO BADGE
--
--   user_penalties (new table): warning / suspension / ban / lift
--   apply_penalty(p_user, p_kind, p_reason)  admin only, reason required
--     · warning      3 warnings in 90 days → automatic 7-day suspension
--     · suspension   7 days: can't book or offer; Eco Badge held 1 level
--                   lower for 30 days
--     · ban          blocked, Eco Badge removed, driver status revoked
--     · lift         ends an active suspension or ban
--   nx_auto_warning(p_user, p_reason)  used by Part 7 (late cancels, no-shows)
--   my_account_status()                the app's red "Account Suspended" screen
--   Blocks (server side): new bookings, rides, ride requests, ride offers.
--   driver_eco_stats: level minus an active badge hold; banned → no badge.
--   admin_users(...), admin_user_detail(p_user)  the "Users" page
--
-- Needs Parts 1–5 and 2026_12_14_b_eco_points.sql.
-- Run once in the SQL Editor. Safe to run again.
-- ===========================================================================


-- ===========================================================================
-- 1. user_penalties
-- ===========================================================================
create table if not exists public.user_penalties (
  id               uuid primary key default gen_random_uuid(),
  user_id          uuid not null references auth.users (id) on delete cascade,
  kind             text not null check (kind in ('warning', 'suspension', 'ban', 'lift')),
  reason           text not null,
  auto             boolean not null default false,
  starts_at        timestamptz not null default now(),
  ends_at          timestamptz,           -- suspension end (null for ban = forever)
  badge_hold_until timestamptz,           -- suspension: badge held lower until then
  badge_from       text,                  -- level when suspended
  badge_to         text,                  -- held level (one lower)
  lifted_at        timestamptz,
  lifted_by        uuid,
  created_by       uuid,                  -- null = System
  created_at       timestamptz not null default now()
);

create index if not exists user_penalties_user_idx on public.user_penalties (user_id, created_at desc);

alter table public.user_penalties enable row level security;

drop policy if exists user_penalties_select on public.user_penalties;
create policy user_penalties_select on public.user_penalties
  for select to authenticated
  using (user_id = auth.uid() or public.nx_is_admin_user());

revoke insert, update, delete on public.user_penalties from anon, authenticated;
grant select on public.user_penalties to authenticated;


-- ===========================================================================
-- 2. Helpers
-- ===========================================================================

-- Active block: ('banned' | 'suspended', reason, ends_at) or no row.
create or replace function public.nx_active_block(p_user uuid)
returns table (status text, reason text, ends_at timestamptz)
language sql stable security definer set search_path = public
as $$
  select case when p.kind = 'ban' then 'banned' else 'suspended' end, p.reason, p.ends_at
  from user_penalties p
  where p.user_id = p_user
    and p.lifted_at is null
    and (p.kind = 'ban' or (p.kind = 'suspension' and p.ends_at > now()))
  order by (p.kind = 'ban') desc, p.ends_at desc nulls first
  limit 1;
$$;

revoke all on function public.nx_active_block(uuid) from public, anon, authenticated;

-- Raises the red message when the user may not book / offer.
create or replace function public.nx_require_not_blocked(p_user uuid, p_what text)
returns void
language plpgsql stable security definer set search_path = public
as $$
declare b record;
begin
  if p_user is null then return; end if;
  select * into b from nx_active_block(p_user);
  if b.status = 'banned' then
    raise exception using message = 'Your account is banned. You can''t ' || p_what || '.', hint = 'nexride_user';
  elsif b.status = 'suspended' then
    raise exception using
      message = 'Your account is suspended until '
                || to_char(b.ends_at at time zone 'Asia/Kuala_Lumpur', 'FMDD Mon YYYY, HH12:MI AM')
                || '. You can''t ' || p_what || '.',
      hint = 'nexride_user';
  end if;
end $$;

revoke all on function public.nx_require_not_blocked(uuid, text) from public, anon, authenticated;

-- One level lower.
create or replace function public.nx_eco_lower(p_level text)
returns text language sql immutable as $$
  select case p_level when 'champion' then 'advocate' when 'advocate' then 'starter' else 'none' end;
$$;


-- ===========================================================================
-- 3. Server-side blocks: bookings, rides, ride requests, ride offers
-- ===========================================================================
create or replace function public._nx_block_bookings()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  perform nx_require_not_blocked(new.passenger_id, 'book rides');
  return new;
end $$;

drop trigger if exists nx_block_bookings on public.bookings;
create trigger nx_block_bookings before insert on public.bookings
  for each row execute function public._nx_block_bookings();

create or replace function public._nx_block_rides()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  perform nx_require_not_blocked(new.driver_id, 'offer rides');
  return new;
end $$;

drop trigger if exists nx_block_rides on public.rides;
create trigger nx_block_rides before insert on public.rides
  for each row execute function public._nx_block_rides();

create or replace function public._nx_block_requests()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  perform nx_require_not_blocked(new.passenger_id, 'request rides');
  return new;
end $$;

drop trigger if exists nx_block_requests on public.ride_requests;
create trigger nx_block_requests before insert on public.ride_requests
  for each row execute function public._nx_block_requests();

create or replace function public._nx_block_offers()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  perform nx_require_not_blocked(new.driver_id, 'offer rides');
  return new;
end $$;

drop trigger if exists nx_block_offers on public.ride_offers;
create trigger nx_block_offers before insert on public.ride_offers
  for each row execute function public._nx_block_offers();


-- ===========================================================================
-- 4. The penalty itself (used by apply_penalty and the automatic rules)
-- ===========================================================================
create or replace function public.nx_penalize(
  p_user uuid, p_kind text, p_reason text, p_auto boolean, p_by uuid
)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  v_id     uuid;
  v_name   text := coalesce((select full_name from profiles where id = p_user), 'User');
  v_level  text;
  v_warns  int;
  v_end    timestamptz;
  v_title  text;
  v_body   text;
begin
  if p_kind = 'warning' then
    insert into user_penalties (user_id, kind, reason, auto, created_by)
    values (p_user, 'warning', p_reason, p_auto, p_by) returning id into v_id;

    select count(*) into v_warns from user_penalties
    where user_id = p_user and kind = 'warning' and lifted_at is null
      and created_at > now() - interval '90 days';
    v_title := 'Warning from NexRide';
    v_body  := p_reason || ' (' || v_warns || ' of 3 warnings in 90 days. 3 warnings lead to a 7-day suspension.)';

  elsif p_kind = 'suspension' then
    v_end := now() + interval '7 days';
    begin
      select level into v_level from driver_eco_stats_raw(p_user);
    exception when others then v_level := 'none';
    end;
    insert into user_penalties (user_id, kind, reason, auto, created_by, ends_at,
                                badge_hold_until, badge_from, badge_to)
    values (p_user, 'suspension', p_reason, p_auto, p_by, v_end,
            case when coalesce(v_level, 'none') <> 'none' then now() + interval '30 days' end,
            v_level, nx_eco_lower(coalesce(v_level, 'none')))
    returning id into v_id;
    v_title := 'Account Suspended for 7 Days';
    v_body  := p_reason || '. You can''t book or offer rides until '
               || to_char(v_end at time zone 'Asia/Kuala_Lumpur', 'FMDD Mon, HH12:MI AM') || '.';

  elsif p_kind = 'ban' then
    insert into user_penalties (user_id, kind, reason, auto, created_by)
    values (p_user, 'ban', p_reason, p_auto, p_by) returning id into v_id;
    update profiles set is_verified_driver = false where id = p_user;
    -- Their open requests and upcoming rides stop.
    begin
      update ride_requests set status = 'cancelled'
      where passenger_id = p_user and status::text = 'open';
    exception when others then null;
    end;
    v_title := 'Account Banned';
    v_body  := p_reason || '. Your NexRide account is blocked.';

  elsif p_kind = 'lift' then
    update user_penalties set lifted_at = now(), lifted_by = p_by
    where user_id = p_user and lifted_at is null
      and (kind = 'ban' or (kind = 'suspension' and ends_at > now()));
    insert into user_penalties (user_id, kind, reason, auto, created_by)
    values (p_user, 'lift', p_reason, p_auto, p_by) returning id into v_id;
    v_title := 'Account Restored';
    v_body  := 'You can book and offer rides again. ' || p_reason;
  else
    raise exception using message = 'Unknown action.', hint = 'nexride_user';
  end if;

  begin
    perform nx_notify(p_user, v_title, v_body, 'account_status', v_id::text);
  exception when others then null;
  end;
  begin
    perform nx_push(array[p_user], v_title, v_body, 'account_status', 'general',
                    'account_status', v_id::text, false, null);
  exception when others then null;
  end;
  begin
    perform log_activity('account',
      case p_kind when 'warning' then 'Warned ' when 'suspension' then 'Suspended '
                  when 'ban' then 'Banned ' else 'Lifted the penalty of ' end
      || v_name || case when p_auto then ' (automatic)' else '' end || ' · ' || p_reason,
      'user', p_user::text, jsonb_build_object('kind', p_kind, 'auto', p_auto),
      case when p_by is null then 'system' else null end);
  exception when others then null;
  end;

  -- 3 warnings in 90 days → automatic 7-day suspension (once per 3).
  if p_kind = 'warning' and v_warns >= 3 and v_warns % 3 = 0
     and not exists (select 1 from nx_active_block(p_user)) then
    perform nx_penalize(p_user, 'suspension', '3 warnings in 90 days', true, null);
  end if;

  return v_id;
end $$;

revoke all on function public.nx_penalize(uuid, text, text, boolean, uuid) from public, anon, authenticated;

-- Admin action from the Users page / Reports.
create or replace function public.apply_penalty(p_user uuid, p_kind text, p_reason text)
returns uuid
language plpgsql security definer set search_path = public
as $$
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Only admins can do this.', hint = 'nexride_user';
  end if;
  if coalesce(btrim(p_reason), '') = '' then
    raise exception using message = 'Write a reason first.', hint = 'nexride_user';
  end if;
  if p_kind not in ('warning', 'suspension', 'ban', 'lift') then
    raise exception using message = 'Unknown action.', hint = 'nexride_user';
  end if;
  if p_kind = 'lift' and not exists (select 1 from nx_active_block(p_user)) then
    raise exception using message = 'This user has no active suspension or ban.', hint = 'nexride_user';
  end if;
  if exists (select 1 from profiles where id = p_user and role::text = 'admin') then
    raise exception using message = 'Admins can''t be penalised.', hint = 'nexride_user';
  end if;
  return nx_penalize(p_user, p_kind, btrim(p_reason), false, auth.uid());
end $$;

revoke all on function public.apply_penalty(uuid, text, text) from public, anon;
grant execute on function public.apply_penalty(uuid, text, text) to authenticated;

-- Automatic warning (Part 7: late driver cancels, no-shows). One per reason
-- per 30 days so the same 3 events don't warn twice.
create or replace function public.nx_auto_warning(p_user uuid, p_reason text)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  if exists (select 1 from user_penalties where user_id = p_user and kind = 'warning'
             and auto and reason = p_reason and created_at > now() - interval '30 days') then
    return;
  end if;
  perform nx_penalize(p_user, 'warning', p_reason, true, null);
end $$;

revoke all on function public.nx_auto_warning(uuid, text) from public, anon, authenticated;


-- ===========================================================================
-- 5. The app's account status (red screen)
-- ===========================================================================
create or replace function public.my_account_status()
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare b record;
begin
  select * into b from nx_active_block(auth.uid());
  if b.status is null then
    return jsonb_build_object('status', 'active');
  end if;
  return jsonb_build_object('status', b.status, 'reason', b.reason, 'ends_at', b.ends_at);
end $$;

revoke all on function public.my_account_status() from public, anon;
grant execute on function public.my_account_status() to authenticated;


-- ===========================================================================
-- 6. Eco Badge: driver_eco_stats with the hold / ban
--    driver_eco_stats_raw = item 39's numbers (no penalties);
--    driver_eco_stats     = what everyone sees.
-- ===========================================================================
do $$
begin
  if not exists (select 1 from pg_proc where proname = 'driver_eco_stats_raw'
                 and pronamespace = 'public'::regnamespace) then
    alter function public.driver_eco_stats(uuid) rename to driver_eco_stats_raw;
  end if;
end $$;

revoke all on function public.driver_eco_stats_raw(uuid) from public, anon, authenticated;

drop function if exists public.driver_eco_stats(uuid);

create or replace function public.driver_eco_stats(p_driver uuid)
returns table (
  points_30d         numeric,
  level              text,
  next_level         text,
  points_to_next     numeric,
  expiring_points    numeric,
  expiring_in_days   integer,
  level_after_expiry text,
  lifetime_km_saved  numeric,
  seats_shared       integer,
  earned_level       text,         -- level from points alone
  held_until         timestamptz,  -- badge held lower until then (suspension)
  banned             boolean
)
language plpgsql stable security definer set search_path = public
as $$
declare
  r       record;
  v_hold  record;
  v_ban   boolean;
  v_level text;
  v_next  text;
  rank_of constant jsonb := '{"none":0,"starter":1,"advocate":2,"champion":3}';
begin
  if auth.uid() is null then
    raise exception 'Not signed in';
  end if;
  select * into r from driver_eco_stats_raw(p_driver);

  v_ban := exists (select 1 from user_penalties where user_id = p_driver and kind = 'ban' and lifted_at is null);
  select badge_to, badge_hold_until into v_hold from user_penalties
  where user_id = p_driver and kind = 'suspension' and lifted_at is null
    and badge_hold_until > now()
  order by badge_hold_until desc limit 1;

  v_level := r.level;
  if v_ban then
    v_level := 'none';
  elsif v_hold.badge_to is not null
        and (rank_of ->> r.level)::int > (rank_of ->> v_hold.badge_to)::int then
    v_level := v_hold.badge_to;
  end if;
  v_next := case v_level when 'none' then 'starter' when 'starter' then 'advocate'
                         when 'advocate' then 'champion' end;

  points_30d         := r.points_30d;
  level              := v_level;
  next_level         := v_next;
  points_to_next     := case when v_next is null then 0
                             else greatest(round(nx_eco_target(v_next) - r.points_30d, 1), 0) end;
  expiring_points    := r.expiring_points;
  expiring_in_days   := r.expiring_in_days;
  level_after_expiry := case when v_level <> r.level then v_level else r.level_after_expiry end;
  lifetime_km_saved  := r.lifetime_km_saved;
  seats_shared       := r.seats_shared;
  earned_level       := r.level;
  held_until         := case when v_level <> r.level and not v_ban then v_hold.badge_hold_until end;
  banned             := v_ban;
  return next;
end $$;

revoke all on function public.driver_eco_stats(uuid) from public, anon;
grant execute on function public.driver_eco_stats(uuid) to authenticated;


-- ===========================================================================
-- 7. Admin "Users" page
-- ===========================================================================
create or replace function public.admin_users(
  p_filter text default 'all',      -- all | passengers | drivers | suspended | banned
  p_search text default null,
  p_limit  int  default 50,
  p_offset int  default 0
)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  v_q     text := nullif(lower(btrim(coalesce(p_search, ''))), '');
  v_rows  jsonb;
  v_total int;
  v_kpis  jsonb;
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Only admins can do this.', hint = 'nexride_user';
  end if;

  with base as (
    select p.id, p.full_name, p.avatar_url, p.phone, p.gender::text as gender, u.email,
           coalesce(p.is_verified_driver, false) as is_driver, p.created_at,
           b.status as block_status, b.ends_at as block_ends,
           (select count(*) from rides r where r.driver_id = p.id and r.status::text = 'completed')::int as rides_given,
           (select count(*) from bookings k where k.passenger_id = p.id
              and k.status::text in ('accepted', 'completed'))::int as rides_taken,
           (select round(avg(rt.stars)::numeric, 1) from ratings rt where rt.ratee_id = p.id) as rating,
           (select count(*) from user_penalties w where w.user_id = p.id and w.kind = 'warning'
              and w.lifted_at is null and w.created_at > now() - interval '90 days')::int as warnings_90d,
           (select count(*) from bookings k join rides r on r.id = k.ride_id
              where k.passenger_id = p.id and k.status::text = 'no_show'
                and coalesce(r.departure_time, k.created_at) > now() - interval '30 days')::int as no_shows_30d,
           (select count(*) from reports x where x.reported_user_id = p.id)::int as reports
    from profiles p
    join auth.users u on u.id = p.id
    left join lateral (select * from nx_active_block(p.id)) b on true
    where coalesce(p.role::text, '') <> 'admin'
  ), filtered as (
    select * from base
    where (v_q is null or lower(coalesce(full_name, '')) like '%' || v_q || '%'
           or lower(coalesce(email, '')) like '%' || v_q || '%'
           or coalesce(phone, '') like '%' || v_q || '%')
      and case coalesce(p_filter, 'all')
            when 'passengers' then not is_driver
            when 'drivers'    then is_driver
            when 'suspended'  then block_status = 'suspended'
            when 'banned'     then block_status = 'banned'
            else true end
  )
  select (select count(*) from filtered)::int,
         coalesce((select jsonb_agg(to_jsonb(f) order by f.created_at desc)
                   from (select * from filtered order by created_at desc
                         limit greatest(p_limit, 1) offset greatest(p_offset, 0)) f), '[]'::jsonb),
         jsonb_build_object(
           'total',      (select count(*) from base),
           'drivers',    (select count(*) from base where is_driver),
           'passengers', (select count(*) from base where not is_driver),
           'suspended',  (select count(*) from base where block_status = 'suspended'),
           'banned',     (select count(*) from base where block_status = 'banned'),
           'warned_90d', (select count(*) from base where warnings_90d > 0))
  into v_total, v_rows, v_kpis;

  return jsonb_build_object('total', v_total, 'rows', v_rows, 'kpis', v_kpis);
end $$;

revoke all on function public.admin_users(text, text, int, int) from public, anon;
grant execute on function public.admin_users(text, text, int, int) to authenticated;

create or replace function public.admin_user_detail(p_user uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Only admins can do this.', hint = 'nexride_user';
  end if;
  return jsonb_build_object(
    'penalties', coalesce((
      select jsonb_agg(jsonb_build_object(
               'kind', x.kind, 'reason', x.reason, 'auto', x.auto, 'created_at', x.created_at,
               'ends_at', x.ends_at, 'lifted_at', x.lifted_at,
               'by', case when x.created_by is null then 'System'
                          else coalesce((select full_name from profiles where id = x.created_by), 'Admin') end)
             order by x.created_at desc)
      from user_penalties x where x.user_id = p_user), '[]'::jsonb),
    'late_cancels_30d', (
      select count(*) from activity_log a
      where a.actor_id = p_user and a.type = 'trip' and a.action like 'Late cancel%'
        and a.created_at > now() - interval '30 days'),
    'eco', (select to_jsonb(s) from driver_eco_stats(p_user) s));
end $$;

revoke all on function public.admin_user_detail(uuid) from public, anon;
grant execute on function public.admin_user_detail(uuid) to authenticated;

grant execute on function public.apply_penalty(uuid, text, text) to authenticated;
grant execute on function public.my_account_status() to authenticated;
notify pgrst, 'reload schema';
