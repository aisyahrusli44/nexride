-- ===========================================================================
-- NexRide item 53: Wallet balance refunds + admin details pages + dashboard
--
--   wallet_refunds                 a driver asks for their Wallet balance back
--   request_wallet_refund(...)     driver app "Request Balance Refund"
--   mark_wallet_refunded(id)       admin "Mark as Refunded" -> Wallet RM 0.00
--   admin_wallet_refunds(status)   admin "Refund Requests" tab
--   my_wallet_refund()             driver app: the pending refund, if any
--   nx_rides_wallet_check()        no new rides while a refund is pending
--   admin_user_detail(p_user)      + user row, vehicle, emergency contact
--   admin_commission_summary()     + fares_week (Dashboard "Fares This Week")
--
-- Needs 2026_12_24_e_p3_wallet_commission.sql and
-- 2026_12_24_h_p6_users_penalties.sql first.
-- Only the last 4 digits of a bank account are ever stored.
-- Run once in the SQL Editor. Safe to run again.
-- ===========================================================================


-- ===========================================================================
-- 1. wallet_refunds
-- ===========================================================================
create table if not exists public.wallet_refunds (
  id            uuid primary key default gen_random_uuid(),
  driver_id     uuid not null references auth.users (id) on delete cascade,
  amount        numeric(10,2) not null check (amount > 0),
  bank_name     text,
  account_last4 text check (account_last4 is null or account_last4 ~ '^[0-9]{4}$'),
  status        text not null default 'pending' check (status in ('pending', 'refunded')),
  requested_at  timestamptz not null default now(),
  handled_by    uuid references auth.users (id) on delete set null,
  handled_at    timestamptz
);

-- One pending refund per driver.
create unique index if not exists wallet_refunds_one_pending
  on public.wallet_refunds (driver_id) where status = 'pending';
create index if not exists wallet_refunds_status_idx
  on public.wallet_refunds (status, requested_at desc);

alter table public.wallet_refunds enable row level security;

-- Driver: read own rows, and insert own pending row for their exact balance.
drop policy if exists wallet_refunds_select on public.wallet_refunds;
create policy wallet_refunds_select on public.wallet_refunds
  for select to authenticated
  using (driver_id = auth.uid() or public.nx_is_admin_user());

drop policy if exists wallet_refunds_insert on public.wallet_refunds;
create policy wallet_refunds_insert on public.wallet_refunds
  for insert to authenticated
  with check (
    driver_id = auth.uid()
    and status = 'pending'
    and handled_by is null and handled_at is null
    and amount = (select w.balance from public.driver_wallets w where w.driver_id = auth.uid())
  );

-- Admins: update (the app uses mark_wallet_refunded below).
drop policy if exists wallet_refunds_update on public.wallet_refunds;
create policy wallet_refunds_update on public.wallet_refunds
  for update to authenticated
  using (public.nx_is_admin_user())
  with check (public.nx_is_admin_user());

revoke delete on public.wallet_refunds from anon, authenticated;
grant select, insert, update on public.wallet_refunds to authenticated;


-- ===========================================================================
-- 2. Wallet history: allow the "Balance Refund" row (kind = 'refund')
-- ===========================================================================
do $$
declare c record;
begin
  for c in
    select con.conname
    from pg_constraint con
    where con.conrelid = 'public.wallet_transactions'::regclass
      and con.contype = 'c'
      and pg_get_constraintdef(con.oid) ilike '%kind%'
  loop
    execute format('alter table public.wallet_transactions drop constraint %I', c.conname);
  end loop;
  alter table public.wallet_transactions
    add constraint wallet_transactions_kind_check
    check (kind in ('commission', 'topup', 'refund'));
end $$;


-- ===========================================================================
-- 3. Driver: request_wallet_refund(bank, last 4 digits)
-- ===========================================================================
create or replace function public.request_wallet_refund(
  p_bank_name     text default null,
  p_account_last4 text default null
)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_uid   uuid := auth.uid();
  v_bal   numeric;
  v_last4 text := nullif(regexp_replace(coalesce(p_account_last4, ''), '\D', '', 'g'), '');
  v_id    uuid;
begin
  if v_uid is null then
    raise exception using message = 'Please sign in again.', hint = 'nexride_user';
  end if;
  if not exists (select 1 from profiles where id = v_uid and coalesce(is_verified_driver, false)) then
    raise exception using message = 'Only verified drivers have a Driver Wallet.', hint = 'nexride_user';
  end if;
  if v_last4 is not null then
    v_last4 := right(v_last4, 4);
    if length(v_last4) <> 4 then
      raise exception using message = 'Enter the last 4 digits of your bank account.', hint = 'nexride_user';
    end if;
  end if;

  perform nx_wallet_row(v_uid);           -- locks the wallet row
  select balance into v_bal from driver_wallets where driver_id = v_uid;
  if coalesce(v_bal, 0) <= 0 then
    raise exception using message = 'Your Wallet is RM 0.00. There is nothing to refund.', hint = 'nexride_user';
  end if;
  if exists (select 1 from wallet_refunds where driver_id = v_uid and status = 'pending') then
    raise exception using message = 'You already have a refund waiting for Admin.', hint = 'nexride_user';
  end if;

  insert into wallet_refunds (driver_id, amount, bank_name, account_last4)
  values (v_uid, v_bal, nullif(btrim(coalesce(p_bank_name, '')), ''), v_last4)
  returning id into v_id;

  begin
    insert into admin_notifications (type, title, body, link, urgent)
    values ('payment', 'Wallet refund requested',
            coalesce((select full_name from profiles where id = v_uid), 'A driver')
            || ' · ' || nx_money(v_bal), '/wallet-topups', false);
  exception when others then
    raise warning 'refund admin notification failed: %', sqlerrm;
  end;

  perform log_activity('wallet', 'Requested Wallet balance refund ' || nx_money(v_bal),
                       'wallet_refund', v_id::text, jsonb_build_object('amount', v_bal), 'driver');

  return jsonb_build_object('id', v_id, 'amount', v_bal, 'status', 'pending');
end $$;


-- ===========================================================================
-- 4. Admin: mark_wallet_refunded(id)
-- ===========================================================================
create or replace function public.mark_wallet_refunded(p_refund_id uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  f      wallet_refunds;
  w      driver_wallets;
  v_name text;
  v_amt  numeric;
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Only admins can do this.', hint = 'nexride_user';
  end if;
  select * into f from wallet_refunds where id = p_refund_id for update;
  if not found then
    raise exception using message = 'This refund could not be found.', hint = 'nexride_user';
  end if;
  if f.status <> 'pending' then
    raise exception using message = 'This refund was already marked as refunded.', hint = 'nexride_user';
  end if;

  v_name := coalesce((select full_name from profiles where id = f.driver_id), 'Driver');
  w := nx_wallet_row(f.driver_id);
  v_amt := greatest(coalesce(w.balance, 0), 0);   -- whatever is left goes to 0.00

  update driver_wallets set balance = 0, updated_at = now()
  where driver_id = f.driver_id returning * into w;

  if v_amt > 0 then
    insert into wallet_transactions (driver_id, kind, amount, status, reason, balance_after, decided_by, decided_at)
    values (f.driver_id, 'refund', v_amt, 'done', 'Balance Refund', 0, auth.uid(), now());
  end if;

  update wallet_refunds set status = 'refunded', handled_by = auth.uid(), handled_at = now()
  where id = p_refund_id;

  perform nx_notify(f.driver_id, 'Balance Refunded',
    nx_money(f.amount) || ' was transferred to your bank. Your Wallet is now RM 0.00.', 'wallet', null);
  perform nx_push(array[f.driver_id], 'Balance Refunded',
    nx_money(f.amount) || ' was transferred to your bank. Your Wallet is now RM 0.00.',
    'wallet_topup', 'reminders', 'wallet', null, false, 'android');
  perform log_activity('wallet', 'Refunded Wallet balance ' || nx_money(f.amount) || ' to ' || v_name,
                       'wallet_refund', p_refund_id::text,
                       jsonb_build_object('amount', f.amount, 'deducted', v_amt));

  return jsonb_build_object('status', 'refunded', 'balance', 0, 'name', v_name);
end $$;


-- ===========================================================================
-- 5. Lists
-- ===========================================================================
create or replace function public.my_wallet_refund()
returns jsonb
language sql stable security definer set search_path = public
as $$
  select to_jsonb(r) from (
    select id, amount, bank_name, account_last4, status, requested_at, handled_at
    from wallet_refunds
    where driver_id = auth.uid()
    order by (status = 'pending') desc, requested_at desc
    limit 1) r;
$$;

create or replace function public.admin_wallet_refunds(p_status text default 'all')
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Only admins can do this.', hint = 'nexride_user';
  end if;
  return coalesce((
    select jsonb_agg(x order by (x.status = 'pending') desc, x.requested_at desc)
    from (
      select f.id, f.driver_id, f.amount, f.bank_name, f.account_last4, f.status,
             f.requested_at, f.handled_at,
             p.full_name as driver_name, p.avatar_url, p.phone,
             coalesce(w.balance, 0) as balance,
             (select full_name from profiles where id = f.handled_by) as handled_by_name,
             (select m.duitnow_qr_path from driver_payment_methods m where m.driver_id = f.driver_id) as duitnow_qr_path
      from wallet_refunds f
      left join profiles p on p.id = f.driver_id
      left join driver_wallets w on w.driver_id = f.driver_id
      where p_status is null or p_status = 'all' or f.status = p_status
      order by f.requested_at desc
      limit 300
    ) x), '[]'::jsonb);
end $$;


-- ===========================================================================
-- 6. No new rides while a refund is pending (same trigger as Part 3)
-- ===========================================================================
create or replace function public.nx_rides_wallet_check()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_bal numeric;
  v_min numeric := nx_min_wallet();
begin
  if auth.uid() is null or nx_is_admin_user() then
    return new;
  end if;
  if exists (select 1 from wallet_refunds where driver_id = new.driver_id and status = 'pending') then
    raise exception using
      message = 'Your Balance Refund is being processed. You can''t offer rides until you Top Up again.',
      hint = 'nexride_user';
  end if;
  select balance into v_bal from driver_wallets where driver_id = new.driver_id;
  if coalesce(v_bal, 0) < v_min then
    raise exception using
      message = 'Your Wallet is below ' || nx_money(v_min) || '. Top Up to keep offering rides.',
      hint = 'nexride_user';
  end if;
  return new;
end $$;

drop trigger if exists nx_rides_wallet_check on public.rides;
create trigger nx_rides_wallet_check
  before insert on public.rides
  for each row execute function public.nx_rides_wallet_check();


-- ===========================================================================
-- 7. Users details page: the user row, vehicle and emergency contact too
-- ===========================================================================
create or replace function public.admin_user_detail(p_user uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Only admins can do this.', hint = 'nexride_user';
  end if;
  return jsonb_build_object(
    'user', (
      select to_jsonb(x) from (
        select p.id, p.full_name, p.avatar_url, p.phone, p.gender::text as gender, u.email,
               coalesce(p.is_verified_driver, false) as is_driver, p.created_at,
               b.status as block_status, b.ends_at as block_ends,
               (select count(*) from rides r where r.driver_id = p.id and r.status::text = 'completed')::int as rides_given,
               (select count(*) from bookings k where k.passenger_id = p.id
                  and k.status::text in ('accepted', 'completed'))::int as rides_taken,
               (select round(avg(rt.stars)::numeric, 1) from ratings rt where rt.ratee_id = p.id) as rating,
               (select count(*) from ratings rt where rt.ratee_id = p.id)::int as rating_count,
               (select count(*) from user_penalties w where w.user_id = p.id and w.kind = 'warning'
                  and w.lifted_at is null and w.created_at > now() - interval '90 days')::int as warnings_90d,
               (select count(*) from bookings k join rides r on r.id = k.ride_id
                  where k.passenger_id = p.id and k.status::text = 'no_show'
                    and coalesce(r.departure_time, k.created_at) > now() - interval '30 days')::int as no_shows_30d,
               (select count(*) from reports x where x.reported_user_id = p.id)::int as reports
        from profiles p
        join auth.users u on u.id = p.id
        left join lateral (select * from nx_active_block(p.id)) b on true
        where p.id = p_user) x),
    'vehicle', (
      select to_jsonb(v) from (
        select vehicle_model, registration_number, color, seat_capacity
        from vehicles where owner_id = p_user
        order by created_at desc limit 1) v),
    'emergency_contact', (
      select to_jsonb(c) from (
        select name, relationship, phone from emergency_contacts where user_id = p_user) c),
    'wallet_balance', (select balance from driver_wallets where driver_id = p_user),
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


-- ===========================================================================
-- 8. Dashboard Commission card: + fares collected this week
-- ===========================================================================
create or replace function public.admin_commission_summary()
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  v_week timestamptz := date_trunc('week', now() at time zone 'Asia/Kuala_Lumpur') at time zone 'Asia/Kuala_Lumpur';
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Only admins can do this.', hint = 'nexride_user';
  end if;
  return jsonb_build_object(
    'rate',           coalesce((select commission_rate from app_settings limit 1), 10),
    'this_week',      (select coalesce(sum(amount), 0) from wallet_transactions
                       where kind = 'commission' and created_at >= v_week),
    'last_week',      (select coalesce(sum(amount), 0) from wallet_transactions
                       where kind = 'commission' and created_at >= v_week - interval '7 days'
                         and created_at < v_week),
    'trips_week',     (select count(*) from wallet_transactions
                       where kind = 'commission' and created_at >= v_week),
    'fares_week',     (select coalesce(sum(collected), 0) from wallet_transactions
                       where kind = 'commission' and created_at >= v_week),
    'pending_topups', (select count(*) from wallet_transactions where kind = 'topup' and status = 'pending'),
    'pending_refunds',(select count(*) from wallet_refunds where status = 'pending')
  );
end $$;


-- ===========================================================================
-- 9. Access + reload
-- ===========================================================================
revoke all on function public.request_wallet_refund(text, text) from public, anon;
revoke all on function public.mark_wallet_refunded(uuid) from public, anon;
revoke all on function public.my_wallet_refund() from public, anon;
revoke all on function public.admin_wallet_refunds(text) from public, anon;
revoke all on function public.admin_user_detail(uuid) from public, anon;
revoke all on function public.admin_commission_summary() from public, anon;

grant execute on function public.request_wallet_refund(text, text) to authenticated;
grant execute on function public.mark_wallet_refunded(uuid) to authenticated;
grant execute on function public.my_wallet_refund() to authenticated;
grant execute on function public.admin_wallet_refunds(text) to authenticated;
grant execute on function public.admin_user_detail(uuid) to authenticated;
grant execute on function public.admin_commission_summary() to authenticated;

notify pgrst, 'reload schema';
