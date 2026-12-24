-- ===========================================================================
-- NexRide, item 52 · Part 3: DRIVER WALLET + COMMISSION + ADMIN
--
--   Tables: driver_wallets, wallet_transactions (you asked for both)
--   Storage: private bucket 'wallet-receipts' (top-up receipts; only the
--            driver and admins can open them)
--   Functions:
--     take_commission(ride)      at End Trip, once per ride, skips no-shows
--     topup_reference()          a new unique reference NXW-<initials>-<4 digits>
--     submit_topup(amount, reference, receipt_path)   RM 5 / 10 / 20 → Pending
--     decide_topup(id, approve, reason)   admin; reject needs a reason
--     my_wallet()                the driver's balance, totals and history
--     admin_wallet_topups(status), admin_wallet_kpis(), admin_commission_summary()
--   Offering a ride is refused when the balance is below min_wallet_balance:
--     "Your Wallet is below RM 1.00. Top Up to keep offering rides."
--   Every decision and settings change goes to the activity log.
--
-- Needs Parts 1–2. Run once in the SQL Editor. Safe to run again.
-- ===========================================================================


-- ===========================================================================
-- 1. Tables
-- ===========================================================================
create table if not exists public.driver_wallets (
  driver_id        uuid primary key references auth.users (id) on delete cascade,
  balance          numeric(10,2) not null default 0,
  earned_total     numeric(10,2) not null default 0,   -- collected − commission
  commission_total numeric(10,2) not null default 0,
  low_notified_at  timestamptz,
  updated_at       timestamptz   not null default now()
);

create table if not exists public.wallet_transactions (
  id           uuid primary key default gen_random_uuid(),
  driver_id    uuid not null references auth.users (id) on delete cascade,
  kind         text not null check (kind in ('commission', 'topup')),
  amount       numeric(10,2) not null check (amount >= 0),
  status       text not null default 'pending'
               check (status in ('pending', 'approved', 'rejected', 'done')),
  reference    text,
  receipt_path text,
  reason       text,
  ride_id      uuid references public.rides (id) on delete set null,
  collected    numeric(10,2),          -- commission rows: what the driver collected
  rate         numeric(5,2),           -- commission rows: % used
  balance_after numeric(10,2),
  decided_by   uuid references auth.users (id) on delete set null,
  decided_at   timestamptz,
  created_at   timestamptz not null default now()
);

create unique index if not exists wallet_tx_reference_uq
  on public.wallet_transactions (reference) where reference is not null;
create unique index if not exists wallet_tx_commission_once
  on public.wallet_transactions (ride_id) where kind = 'commission';
create index if not exists wallet_tx_driver_idx
  on public.wallet_transactions (driver_id, created_at desc);
create index if not exists wallet_tx_status_idx
  on public.wallet_transactions (kind, status, created_at desc);

alter table public.driver_wallets      enable row level security;
alter table public.wallet_transactions enable row level security;

-- Read only: the driver sees their own; admins see all. All writes go
-- through the functions below.
drop policy if exists driver_wallets_select on public.driver_wallets;
create policy driver_wallets_select on public.driver_wallets
  for select to authenticated
  using (driver_id = auth.uid() or public.nx_is_admin_user());

drop policy if exists wallet_tx_select on public.wallet_transactions;
create policy wallet_tx_select on public.wallet_transactions
  for select to authenticated
  using (driver_id = auth.uid() or public.nx_is_admin_user());

revoke insert, update, delete on public.driver_wallets, public.wallet_transactions from anon, authenticated;
grant select on public.driver_wallets, public.wallet_transactions to authenticated;


-- ===========================================================================
-- 2. Receipts bucket (private)
--    Path: <driver id>/<reference>.jpg
-- ===========================================================================
insert into storage.buckets (id, name, public)
values ('wallet-receipts', 'wallet-receipts', false)
on conflict (id) do update set public = false;

drop policy if exists wallet_receipts_insert on storage.objects;
create policy wallet_receipts_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'wallet-receipts'
              and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists wallet_receipts_update on storage.objects;
create policy wallet_receipts_update on storage.objects
  for update to authenticated
  using (bucket_id = 'wallet-receipts'
         and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists wallet_receipts_select on storage.objects;
create policy wallet_receipts_select on storage.objects
  for select to authenticated
  using (bucket_id = 'wallet-receipts'
         and ((storage.foldername(name))[1] = auth.uid()::text
              or public.nx_is_admin_user()));


-- ===========================================================================
-- 3. Helpers
-- ===========================================================================
create or replace function public.nx_wallet_row(p_driver uuid)
returns public.driver_wallets
language plpgsql security definer set search_path = public
as $$
declare w driver_wallets;
begin
  insert into driver_wallets (driver_id) values (p_driver) on conflict do nothing;
  select * into w from driver_wallets where driver_id = p_driver for update;
  return w;
end $$;

create or replace function public.nx_min_wallet()
returns numeric
language sql stable security definer set search_path = public
as $$ select coalesce((select min_wallet_balance from app_settings limit 1), 1.00); $$;

create or replace function public.nx_money(p numeric)
returns text
language sql immutable
as $$ select 'RM ' || to_char(coalesce(p, 0), 'FM999990.00'); $$;

revoke all on function public.nx_wallet_row(uuid) from public, anon, authenticated;
grant execute on function public.nx_min_wallet() to authenticated;
grant execute on function public.nx_money(numeric) to authenticated;

-- "Wallet Low" push, at most once a day.
create or replace function public.nx_wallet_low_push(p_driver uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare w driver_wallets;
begin
  select * into w from driver_wallets where driver_id = p_driver;
  if w.driver_id is null or w.balance >= nx_min_wallet() then
    return;
  end if;
  if w.low_notified_at is not null and w.low_notified_at > now() - interval '1 day' then
    return;
  end if;
  update driver_wallets set low_notified_at = now() where driver_id = p_driver;
  perform nx_notify(p_driver, 'Wallet Low',
    'Your Wallet is ' || nx_money(w.balance) || '. Top Up to keep offering rides.', 'wallet', null);
  perform nx_push(array[p_driver], 'Wallet Low',
    'Your Wallet is ' || nx_money(w.balance) || '. Top Up to keep offering rides.',
    'wallet_low', 'reminders', 'wallet', null, false, 'android');
exception when others then
  raise warning 'wallet low push failed: %', sqlerrm;
end $$;

revoke all on function public.nx_wallet_low_push(uuid) from public, anon, authenticated;


-- ===========================================================================
-- 4. take_commission: once per ride at End Trip. No-show passengers are
--    skipped (no fare, no commission).
-- ===========================================================================
create or replace function public.take_commission(p_ride uuid)
returns numeric
language plpgsql security definer set search_path = public
as $$
declare
  r         rides%rowtype;
  v_collect numeric;
  v_rate    numeric := coalesce((select commission_rate from app_settings limit 1), 10);
  v_comm    numeric;
  w         driver_wallets;
begin
  select * into r from rides where id = p_ride;
  if not found then
    return 0;
  end if;
  if exists (select 1 from wallet_transactions where ride_id = p_ride and kind = 'commission') then
    return 0;   -- already taken
  end if;

  select coalesce(sum(coalesce(b.fare_locked, r.fare)), 0) into v_collect
  from bookings b
  where b.ride_id = p_ride and b.status::text in ('accepted', 'completed');

  v_comm := round(v_collect * v_rate / 100, 2);
  w := nx_wallet_row(r.driver_id);

  update driver_wallets
  set balance          = balance - v_comm,
      commission_total = commission_total + v_comm,
      earned_total     = earned_total + (v_collect - v_comm),
      updated_at       = now()
  where driver_id = r.driver_id
  returning * into w;

  insert into wallet_transactions (driver_id, kind, amount, status, ride_id, collected, rate, balance_after)
  values (r.driver_id, 'commission', v_comm, 'done', p_ride, v_collect, v_rate, w.balance)
  on conflict do nothing;

  begin
    perform log_activity('wallet',
      'Commission ' || nx_money(v_comm) || ' (' || trim(to_char(v_rate, 'FM990.##')) || '%) taken from '
      || coalesce(nx_first_name(r.driver_id), 'Driver') || ' for ' || coalesce(nx_ride_route(p_ride), 'a trip'),
      'ride', p_ride::text,
      jsonb_build_object('collected', v_collect, 'commission', v_comm, 'balance_after', w.balance));
  exception when others then null;
  end;

  perform nx_wallet_low_push(r.driver_id);
  return v_comm;
end $$;

revoke all on function public.take_commission(uuid) from public, anon, authenticated;

create or replace function public.nx_trip_commission()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if new.trip_status = 'completed' and old.trip_status is distinct from 'completed' then
    begin
      perform take_commission(new.id);
    exception when others then
      raise warning 'take_commission failed for %: %', new.id, sqlerrm;   -- never block End Trip
    end;
  end if;
  return new;
end $$;

drop trigger if exists nx_trip_commission on public.rides;
create trigger nx_trip_commission
  after update of trip_status on public.rides
  for each row execute function public.nx_trip_commission();


-- ===========================================================================
-- 5. Top up
-- ===========================================================================
create or replace function public.topup_reference()
returns text
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_init text;
  v_ref  text;
  i      int := 0;
begin
  if auth.uid() is null then
    raise exception using message = 'Please sign in again.', hint = 'nexride_user';
  end if;
  select upper(coalesce(string_agg(left(w, 1), ''), 'NX'))
  into v_init
  from (select w from regexp_split_to_table(
          coalesce((select full_name from profiles where id = auth.uid()), 'NexRide'), '\s+') w
        where w ~ '^[A-Za-z]' limit 2) s;
  loop
    v_ref := 'NXW-' || coalesce(nullif(v_init, ''), 'NX') || '-' || lpad((floor(random() * 10000))::int::text, 4, '0');
    exit when not exists (select 1 from wallet_transactions where reference = v_ref);
    i := i + 1;
    if i > 20 then
      raise exception using message = 'Please try again.', hint = 'nexride_user';
    end if;
  end loop;
  return v_ref;
end $$;

revoke all on function public.topup_reference() from public, anon;
grant execute on function public.topup_reference() to authenticated;

create or replace function public.submit_topup(p_amount numeric, p_reference text, p_receipt_path text)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  v_id uuid;
begin
  if auth.uid() is null then
    raise exception using message = 'Please sign in again.', hint = 'nexride_user';
  end if;
  if not exists (select 1 from profiles where id = auth.uid() and coalesce(is_verified_driver, false)) then
    raise exception using message = 'Only verified Drivers have a Wallet.', hint = 'nexride_user';
  end if;
  if p_amount not in (5, 10, 20) then
    raise exception using message = 'Choose RM 5, RM 10 or RM 20.', hint = 'nexride_user';
  end if;
  if coalesce(p_reference, '') !~ '^NXW-[A-Z]{1,3}-[0-9]{4}$' then
    raise exception using message = 'This reference is not valid. Close and open Top Up again.', hint = 'nexride_user';
  end if;
  if coalesce(btrim(p_receipt_path), '') = '' then
    raise exception using message = 'Upload your transfer receipt first.', hint = 'nexride_user';
  end if;
  if exists (select 1 from wallet_transactions where reference = p_reference) then
    raise exception using message = 'This reference was already used. Close and open Top Up again.', hint = 'nexride_user';
  end if;
  if (select count(*) from wallet_transactions
      where driver_id = auth.uid() and kind = 'topup' and status = 'pending') >= 3 then
    raise exception using message = 'You already have 3 top-ups waiting for approval.', hint = 'nexride_user';
  end if;

  perform nx_wallet_row(auth.uid());
  insert into wallet_transactions (driver_id, kind, amount, status, reference, receipt_path)
  values (auth.uid(), 'topup', p_amount, 'pending', p_reference, p_receipt_path)
  returning id into v_id;

  perform log_activity('wallet', 'Submitted top-up ' || nx_money(p_amount) || ' · ' || p_reference,
                       'wallet_transaction', v_id::text, jsonb_build_object('amount', p_amount), 'driver');
  return v_id;
end $$;

revoke all on function public.submit_topup(numeric, text, text) from public, anon;
grant execute on function public.submit_topup(numeric, text, text) to authenticated;

create or replace function public.decide_topup(p_id uuid, p_approve boolean, p_reason text default null)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  t      wallet_transactions;
  w      driver_wallets;
  v_name text;
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Only admins can do this.', hint = 'nexride_user';
  end if;
  select * into t from wallet_transactions where id = p_id and kind = 'topup' for update;
  if not found then
    raise exception using message = 'This top-up could not be found.', hint = 'nexride_user';
  end if;
  if t.status <> 'pending' then
    raise exception using message = 'This top-up was already decided.', hint = 'nexride_user';
  end if;
  if not p_approve and coalesce(btrim(p_reason), '') = '' then
    raise exception using message = 'Write a reason to reject this top-up.', hint = 'nexride_user';
  end if;

  v_name := coalesce((select full_name from profiles where id = t.driver_id), 'Driver');
  w := nx_wallet_row(t.driver_id);

  if p_approve then
    update driver_wallets set balance = balance + t.amount, low_notified_at = null, updated_at = now()
    where driver_id = t.driver_id returning * into w;
    update wallet_transactions
    set status = 'approved', decided_by = auth.uid(), decided_at = now(), balance_after = w.balance
    where id = p_id;
    perform nx_notify(t.driver_id, 'Top Up Approved',
      nx_money(t.amount) || ' added to your Wallet. Balance: ' || nx_money(w.balance) || '.', 'wallet', null);
    perform nx_push(array[t.driver_id], 'Top Up Approved',
      nx_money(t.amount) || ' added to your Wallet. Balance: ' || nx_money(w.balance) || '.',
      'wallet_topup', 'reminders', 'wallet', null, false, 'android');
    perform log_activity('wallet', 'Approved top-up ' || nx_money(t.amount) || ' for ' || v_name
                         || ' · ' || t.reference, 'wallet_transaction', p_id::text,
                         jsonb_build_object('amount', t.amount, 'balance_after', w.balance));
  else
    update wallet_transactions
    set status = 'rejected', reason = btrim(p_reason), decided_by = auth.uid(), decided_at = now()
    where id = p_id;
    perform nx_notify(t.driver_id, 'Top Up Rejected',
      nx_money(t.amount) || ' top-up was rejected: ' || btrim(p_reason), 'wallet', null);
    perform nx_push(array[t.driver_id], 'Top Up Rejected',
      nx_money(t.amount) || ' top-up was rejected: ' || btrim(p_reason),
      'wallet_topup', 'reminders', 'wallet', null, false, 'android');
    perform log_activity('wallet', 'Rejected top-up ' || nx_money(t.amount) || ' for ' || v_name
                         || ' · ' || btrim(p_reason), 'wallet_transaction', p_id::text,
                         jsonb_build_object('amount', t.amount, 'reason', btrim(p_reason)));
  end if;
  return jsonb_build_object('status', case when p_approve then 'approved' else 'rejected' end,
                            'balance', w.balance);
end $$;

revoke all on function public.decide_topup(uuid, boolean, text) from public, anon;
grant execute on function public.decide_topup(uuid, boolean, text) to authenticated;


-- ===========================================================================
-- 6. my_wallet(): balance card + history for the driver app
-- ===========================================================================
create or replace function public.my_wallet()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  w driver_wallets;
begin
  if auth.uid() is null then
    raise exception using message = 'Please sign in again.', hint = 'nexride_user';
  end if;
  insert into driver_wallets (driver_id) values (auth.uid()) on conflict do nothing;
  select * into w from driver_wallets where driver_id = auth.uid();
  return jsonb_build_object(
    'balance',          w.balance,
    'earned_total',     w.earned_total,
    'commission_total', w.commission_total,
    'min_balance',      nx_min_wallet(),
    'rate',             coalesce((select commission_rate from app_settings limit 1), 10),
    'month', (select jsonb_build_object(
                'trips',      count(*),
                'collected',  coalesce(sum(collected), 0),
                'commission', coalesce(sum(amount), 0),
                'earned',     coalesce(sum(collected - amount), 0))
              from wallet_transactions
              where driver_id = auth.uid() and kind = 'commission'
                and created_at >= date_trunc('month', now() at time zone 'Asia/Kuala_Lumpur') at time zone 'Asia/Kuala_Lumpur'),
    'pending_topups',   (select count(*) from wallet_transactions
                         where driver_id = auth.uid() and kind = 'topup' and status = 'pending'),
    'history', coalesce((
      select jsonb_agg(x order by x.created_at desc)
      from (
        select t.id, t.kind, t.amount, t.status, t.reference, t.reason, t.created_at,
               t.balance_after, t.collected, t.rate,
               case when t.ride_id is not null then nx_ride_route(t.ride_id) end as route
        from wallet_transactions t
        where t.driver_id = auth.uid()
        order by t.created_at desc
        limit 50
      ) x), '[]'::jsonb),
    'pay', (select jsonb_build_object('bank', pay_bank, 'name', pay_account_name,
                                      'account', pay_account_no, 'qr', pay_qr_url)
            from app_settings limit 1)
  );
end $$;

revoke all on function public.my_wallet() from public, anon;
grant execute on function public.my_wallet() to authenticated;


-- ===========================================================================
-- 7. Offering a ride needs enough Wallet balance.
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
-- 8. Admin: top-ups list, KPIs, commission summary
-- ===========================================================================
create or replace function public.admin_wallet_topups(p_status text default 'pending')
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Only admins can do this.', hint = 'nexride_user';
  end if;
  return coalesce((
    select jsonb_agg(x order by x.created_at desc)
    from (
      select t.id, t.driver_id, t.amount, t.status, t.reference, t.receipt_path, t.reason,
             t.created_at, t.decided_at,
             p.full_name as driver_name, p.avatar_url,
             coalesce(w.balance, 0) as balance,
             (select full_name from profiles where id = t.decided_by) as decided_by_name
      from wallet_transactions t
      left join profiles p on p.id = t.driver_id
      left join driver_wallets w on w.driver_id = t.driver_id
      where t.kind = 'topup' and (p_status is null or p_status = 'all' or t.status = p_status)
      order by t.created_at desc
      limit 300
    ) x), '[]'::jsonb);
end $$;

create or replace function public.admin_wallet_kpis()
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
    'pending_count',  (select count(*) from wallet_transactions where kind = 'topup' and status = 'pending'),
    'pending_amount', (select coalesce(sum(amount), 0) from wallet_transactions where kind = 'topup' and status = 'pending'),
    'approved_week',  (select coalesce(sum(amount), 0) from wallet_transactions
                       where kind = 'topup' and status = 'approved' and decided_at >= v_week),
    'commission_week',(select coalesce(sum(amount), 0) from wallet_transactions
                       where kind = 'commission' and created_at >= v_week),
    'low_wallets',    (select count(*) from driver_wallets w join profiles p on p.id = w.driver_id
                       where coalesce(p.is_verified_driver, false) and w.balance < nx_min_wallet())
  );
end $$;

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
    'pending_topups', (select count(*) from wallet_transactions where kind = 'topup' and status = 'pending')
  );
end $$;

revoke all on function public.admin_wallet_topups(text) from public, anon;
revoke all on function public.admin_wallet_kpis() from public, anon;
revoke all on function public.admin_commission_summary() from public, anon;
grant execute on function public.admin_wallet_topups(text) to authenticated;
grant execute on function public.admin_wallet_kpis() to authenticated;
grant execute on function public.admin_commission_summary() to authenticated;


-- ===========================================================================
-- 9. Admin notification for a new top-up (bell on the web console)
-- ===========================================================================
create or replace function public.nx_topup_admin_notify()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if new.kind = 'topup' and new.status = 'pending' then
    begin
      insert into admin_notifications (type, title, body, link, urgent)
      values ('payment', 'Wallet top-up waiting',
              coalesce((select full_name from profiles where id = new.driver_id), 'A driver')
              || ' · ' || nx_money(new.amount) || ' · ' || coalesce(new.reference, ''),
              '/wallet-topups', false);
    exception when others then
      raise warning 'top-up admin notification failed: %', sqlerrm;
    end;
  end if;
  return new;
end $$;

drop trigger if exists nx_topup_admin_notify on public.wallet_transactions;
create trigger nx_topup_admin_notify
  after insert on public.wallet_transactions
  for each row execute function public.nx_topup_admin_notify();


grant execute on function public.my_wallet() to authenticated;
grant execute on function public.topup_reference() to authenticated;
grant execute on function public.submit_topup(numeric, text, text) to authenticated;
grant execute on function public.decide_topup(uuid, boolean, text) to authenticated;
notify pgrst, 'reload schema';
