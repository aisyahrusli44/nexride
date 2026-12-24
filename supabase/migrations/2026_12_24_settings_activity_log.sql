-- ===========================================================================
-- NexRide, item 50: app settings + activity log (foundation for the new
-- business rules: fare, commission, wallet).
--
-- Adds 2 new tables (asked for in item 50):
--   1. app_settings  - one row: fare per KM, commission, minimum wallet
--                      balance, where drivers pay top-ups, terms version.
--   2. activity_log  - who did what and when. Rows can't be edited or deleted.
-- Plus:
--   3. log_activity(...)        - the only way to add a log row.
--   4. admin_activity_log(...)  - the admin web "Activity log" page.
--   5. A trigger that logs every change to app_settings.
--
-- Admin check: public.nx_is_admin_user() (profiles.role = 'admin'), the same
-- one the other NexRide SQL uses. It is created again below in case
-- 2026_12_22_b_gender_women_only.sql has not been run yet.
--
-- Run once in the SQL Editor. Safe to run again.
-- ===========================================================================


-- ===========================================================================
-- 0. Admin check (same as item 43)
-- ===========================================================================
create or replace function public.nx_is_admin_user()
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (select 1 from profiles p where p.id = auth.uid() and p.role::text = 'admin');
$$;
grant execute on function public.nx_is_admin_user() to authenticated;


-- ===========================================================================
-- 1. app_settings: exactly one row
-- ===========================================================================
create table if not exists public.app_settings (
  id                  boolean     primary key default true check (id),  -- single row
  fare_per_km         numeric     not null default 1.00 check (fare_per_km > 0),
  commission_rate     numeric     not null default 10   check (commission_rate between 0 and 20),
  min_wallet_balance  numeric     not null default 1.00 check (min_wallet_balance >= 0),
  pay_bank            text,
  pay_account_name    text,
  pay_account_no      text,
  pay_qr_url          text,
  terms_version       text        not null default '1.0',
  updated_at          timestamptz not null default now(),
  updated_by          uuid        references auth.users (id) on delete set null
);

insert into public.app_settings (id) values (true) on conflict (id) do nothing;

alter table public.app_settings enable row level security;

-- Every signed-in user can read it (fare, commission, minimum balance,
-- terms version, and the pay_* details drivers need to top up).
drop policy if exists app_settings_read on public.app_settings;
create policy app_settings_read on public.app_settings
  for select to authenticated using (true);

-- Only admins can change it. No insert or delete: the one row stays.
drop policy if exists app_settings_admin_update on public.app_settings;
create policy app_settings_admin_update on public.app_settings
  for update to authenticated
  using (public.nx_is_admin_user())
  with check (public.nx_is_admin_user());

revoke all on public.app_settings from anon;
revoke insert, delete, truncate on public.app_settings from authenticated;
grant select, update on public.app_settings to authenticated;


-- ===========================================================================
-- 2. activity_log
-- ===========================================================================
create table if not exists public.activity_log (
  id           bigint      generated always as identity primary key,
  created_at   timestamptz not null default now(),
  actor_id     uuid        references auth.users (id) on delete set null,  -- null = System
  actor_role   text        not null
               check (actor_role in ('admin', 'driver', 'passenger', 'system')),
  type         text        not null
               check (type in ('trip', 'wallet', 'driver', 'settings', 'place',
                               'account', 'sos', 'payment')),
  action       text        not null,
  target_type  text,
  target_id    text,
  details      jsonb       not null default '{}'::jsonb
);

create index if not exists activity_log_created_idx on public.activity_log (created_at desc);
create index if not exists activity_log_type_idx    on public.activity_log (type, created_at desc);

alter table public.activity_log enable row level security;

-- Admins can read. Nobody inserts directly (only through log_activity),
-- and nobody can update or delete.
drop policy if exists activity_log_admin_read on public.activity_log;
create policy activity_log_admin_read on public.activity_log
  for select to authenticated using (public.nx_is_admin_user());

revoke all on public.activity_log from anon, authenticated;
grant select on public.activity_log to authenticated;

-- Records can't be edited or deleted, by anyone (also not from the SQL Editor).
create or replace function public._activity_log_locked()
returns trigger
language plpgsql
as $$
begin
  raise exception 'Activity log records can''t be changed or deleted.'
    using hint = 'nexride_user';
end $$;

drop trigger if exists activity_log_locked on public.activity_log;
create trigger activity_log_locked
  before update or delete on public.activity_log
  for each row execute function public._activity_log_locked();


-- ===========================================================================
-- 3. log_activity: the only way in
--    Who did it is taken from the session, never from the caller:
--      no session (triggers, cron)   -> System
--      admin                         -> admin
--      anyone else                   -> driver / passenger
--    Students can only log trip, wallet, payment, sos and account rows.
-- ===========================================================================
create or replace function public.log_activity(
  p_type        text,
  p_action      text,
  p_target_type text  default null,
  p_target_id   text  default null,
  p_details     jsonb default '{}'::jsonb,
  p_as_role     text  default null   -- 'driver' or 'passenger', for students
)
returns bigint
language plpgsql security definer set search_path = public
as $$
declare
  v_uid   uuid := auth.uid();
  v_role  text;
  v_type  text := lower(btrim(coalesce(p_type, '')));
  v_text  text := btrim(coalesce(p_action, ''));
  v_id    bigint;
begin
  if v_text = '' then
    raise exception 'Activity needs an action.' using hint = 'nexride_user';
  end if;

  if v_uid is null then
    v_role := 'system';
  elsif public.nx_is_admin_user() then
    v_role := 'admin';
  elsif lower(coalesce(p_as_role, '')) in ('driver', 'passenger') then
    v_role := lower(p_as_role);
  elsif exists (select 1 from profiles p
                where p.id = v_uid and coalesce(p.is_verified_driver, false)) then
    v_role := 'driver';
  else
    v_role := 'passenger';
  end if;

  if v_role in ('driver', 'passenger')
     and v_type not in ('trip', 'wallet', 'payment', 'sos', 'account') then
    raise exception 'Not allowed.' using hint = 'nexride_user';
  end if;

  insert into public.activity_log
    (actor_id, actor_role, type, action, target_type, target_id, details)
  values
    (v_uid, v_role, v_type, left(v_text, 300),
     nullif(btrim(coalesce(p_target_type, '')), ''),
     nullif(btrim(coalesce(p_target_id, '')), ''),
     coalesce(p_details, '{}'::jsonb))
  returning id into v_id;
  return v_id;
end $$;

revoke all on function public.log_activity(text, text, text, text, jsonb, text) from public, anon;
grant execute on function public.log_activity(text, text, text, text, jsonb, text) to authenticated;


-- ===========================================================================
-- 4. admin_activity_log: one page of the log for the admin web
--    p_types:  null = All, e.g. {'wallet','payment'} for the Wallet chip
--    p_search: part of the person's name, the action or an ID
--    total_count is the number of rows for this filter (for "Showing x of y").
-- ===========================================================================
drop function if exists public.admin_activity_log(text[], text, int, int);
create function public.admin_activity_log(
  p_types  text[] default null,
  p_search text   default null,
  p_limit  int    default 25,
  p_offset int    default 0
)
returns table (
  id           bigint,
  created_at   timestamptz,
  actor_id     uuid,
  actor_name   text,
  actor_role   text,
  type         text,
  action       text,
  target_type  text,
  target_id    text,
  details      jsonb,
  total_count  bigint
)
language plpgsql stable security definer set search_path = public
as $$
#variable_conflict use_column
declare
  v_q text := nullif(btrim(coalesce(p_search, '')), '');
begin
  if not public.nx_is_admin_user() then
    raise exception 'Admins only.' using hint = 'nexride_user';
  end if;

  return query
  with base as (
    select l.*,
           case when l.actor_id is null then 'System'
                else coalesce(nullif(btrim(p.full_name), ''), 'Unknown user') end as who
    from public.activity_log l
    left join public.profiles p on p.id = l.actor_id
  ),
  hits as (
    select r.* from base r
    where (p_types is null or cardinality(p_types) = 0 or r.type = any (p_types))
      and (v_q is null
           or r.who ilike '%' || v_q || '%'
           or r.action ilike '%' || v_q || '%'
           or r.id::text = v_q
           or coalesce(r.target_id, '') ilike '%' || v_q || '%')
  )
  select h.id, h.created_at, h.actor_id, h.who, h.actor_role, h.type, h.action,
         h.target_type, h.target_id, h.details,
         count(*) over ()::bigint
  from hits h
  order by h.created_at desc, h.id desc
  limit greatest(1, least(coalesce(p_limit, 25), 5000))
  offset greatest(0, coalesce(p_offset, 0));
end $$;

revoke all on function public.admin_activity_log(text[], text, int, int) from public, anon;
grant execute on function public.admin_activity_log(text[], text, int, int) to authenticated;


-- ===========================================================================
-- 5. app_settings changes: stamp who/when and log them
-- ===========================================================================
create or replace function public._app_settings_changed()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_changes jsonb := '{}'::jsonb;
  v_parts   text[] := '{}';
begin
  new.updated_at := now();
  new.updated_by := coalesce(auth.uid(), new.updated_by);

  if new.fare_per_km is distinct from old.fare_per_km then
    v_changes := v_changes || jsonb_build_object('fare_per_km', jsonb_build_array(old.fare_per_km, new.fare_per_km));
    v_parts := v_parts || ('Fare RM ' || to_char(old.fare_per_km, 'FM990.00') || ' → RM '
                           || to_char(new.fare_per_km, 'FM990.00') || ' per KM');
  end if;
  if new.commission_rate is distinct from old.commission_rate then
    v_changes := v_changes || jsonb_build_object('commission_rate', jsonb_build_array(old.commission_rate, new.commission_rate));
    v_parts := v_parts || ('Commission ' || old.commission_rate::text || '% → ' || new.commission_rate::text || '%');
  end if;
  if new.min_wallet_balance is distinct from old.min_wallet_balance then
    v_changes := v_changes || jsonb_build_object('min_wallet_balance', jsonb_build_array(old.min_wallet_balance, new.min_wallet_balance));
    v_parts := v_parts || ('Minimum wallet RM ' || to_char(old.min_wallet_balance, 'FM990.00')
                           || ' → RM ' || to_char(new.min_wallet_balance, 'FM990.00'));
  end if;
  if (new.pay_bank, new.pay_account_name, new.pay_account_no, new.pay_qr_url)
     is distinct from (old.pay_bank, old.pay_account_name, old.pay_account_no, old.pay_qr_url) then
    v_changes := v_changes || jsonb_build_object('pay_details', true);
    v_parts := v_parts || 'Top-up payment details';
  end if;
  if new.terms_version is distinct from old.terms_version then
    v_changes := v_changes || jsonb_build_object('terms_version', jsonb_build_array(old.terms_version, new.terms_version));
    v_parts := v_parts || ('Terms version ' || old.terms_version || ' → ' || new.terms_version);
  end if;

  if cardinality(v_parts) > 0 then
    begin
      perform public.log_activity(
        'settings',
        'Updated settings: ' || array_to_string(v_parts, ' · '),
        'app_settings', null, v_changes);
    exception when others then
      raise warning 'app_settings log: %', sqlerrm;   -- never block the save
    end;
  end if;
  return new;
end $$;

drop trigger if exists app_settings_changed on public.app_settings;
create trigger app_settings_changed
  before update on public.app_settings
  for each row execute function public._app_settings_changed();


notify pgrst, 'reload schema';


-- ===========================================================================
-- How to check
-- ===========================================================================
--   select * from public.app_settings;                         -- one row, RM 1.00, 10%
--   select * from public.activity_log order by id desc limit 20;
--   update public.activity_log set action = 'x' where id = 1;  -- must fail
