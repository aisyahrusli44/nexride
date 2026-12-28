-- ===========================================================================
-- Item 56f – Commission: deducted after every Payment is confirmed
--
--   · Commission = Fare & Commission rate (10%) of the full Trip Total
--     (rides.total_collect = every riding Passenger's fare; no-show and
--     cancelled Passengers are not counted). Deducted ONCE per trip.
--   · End Trip no longer deducts. It only sets ended_at and
--     commission_status = 'pending'.
--   · Driver confirms every Payment -> "Confirm & Pay Commission" ->
--     pay_ride_commission(ride) -> 'paid'.
--   · Not deducted 24 hours after End Trip -> auto_pay_commissions()
--     (pg_cron, every hour) -> 'auto_paid' + "Commission Deducted
--     Automatically" notification.
--   · The Wallet may go below RM 0; Offer a Ride still needs the minimum
--     balance (unchanged).
-- wallet_transactions keeps its existing convention: kind 'commission',
-- amount stored as a positive number (shown as "− RM x" in the app);
-- reason = 'auto' marks an automatic deduction.
-- Run after 2027_01_01_a. Safe to run again.
-- ===========================================================================

-- 1. Ride columns -------------------------------------------------------------
alter table public.rides add column if not exists commission_amount  numeric(6,2);
alter table public.rides add column if not exists commission_status  text default 'pending';
alter table public.rides add column if not exists commission_paid_at timestamptz;
alter table public.rides add column if not exists ended_at           timestamptz;

alter table public.rides drop constraint if exists rides_commission_status_check;
alter table public.rides add constraint rides_commission_status_check
  check (commission_status in ('pending', 'paid', 'auto_paid'));

-- One-time: ended_at from completed_at; rides already charged at End Trip
-- (old rule) are 'paid'.
update public.rides set ended_at = completed_at
where ended_at is null and completed_at is not null;

update public.rides r
set commission_status  = 'paid',
    commission_amount  = t.amount,
    commission_paid_at = coalesce(r.commission_paid_at, t.created_at)
from public.wallet_transactions t
where t.ride_id = r.id and t.kind = 'commission'
  and r.commission_status is distinct from 'paid'
  and r.commission_status is distinct from 'auto_paid';


-- 2. End Trip: no deduction any more, only ended_at + pending ----------------
drop trigger if exists nx_trip_commission on public.rides;

create or replace function public.nx_trip_commission()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_rate  numeric := coalesce((select commission_rate from app_settings limit 1), 10);
  v_total numeric;
begin
  if new.trip_status = 'completed' and old.trip_status is distinct from 'completed' then
    new.ended_at := coalesce(new.ended_at, new.completed_at, now());
    if coalesce(new.commission_status, 'pending') = 'pending'
       and not exists (select 1 from wallet_transactions where ride_id = new.id and kind = 'commission') then
      select coalesce(sum(coalesce(b.fare_locked, 0)), 0) into v_total
      from bookings b where b.ride_id = new.id and b.status::text in ('accepted', 'completed');
      new.commission_status := 'pending';
      new.commission_amount := round(coalesce(new.total_collect, v_total) * v_rate / 100, 2);
    end if;
  end if;
  return new;
end $$;

create trigger nx_trip_commission
  before update of trip_status on public.rides
  for each row execute function public.nx_trip_commission();


-- 3. The one place a commission is deducted ----------------------------------
-- p_auto: true = 24-hour automatic deduction. Locks the ride row, so it can
-- never be deducted twice.
create or replace function public.nx_charge_ride_commission(p_ride uuid, p_auto boolean)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  r       rides%rowtype;
  w       driver_wallets;
  v_rate  numeric := coalesce((select commission_rate from app_settings limit 1), 10);
  v_total numeric;
  v_comm  numeric;
  v_code  text;
  v_tx    uuid;
begin
  select * into r from rides where id = p_ride for update;
  if not found then
    raise exception using message = 'This ride could not be found.', hint = 'nexride_user';
  end if;

  if r.commission_status in ('paid', 'auto_paid')
     or exists (select 1 from wallet_transactions where ride_id = p_ride and kind = 'commission') then
    if r.commission_status not in ('paid', 'auto_paid') then
      update rides set commission_status = 'paid', commission_paid_at = coalesce(commission_paid_at, now())
      where id = p_ride;
    end if;
    select * into w from driver_wallets where driver_id = r.driver_id;
    return jsonb_build_object('status', 'already_paid', 'amount', coalesce(r.commission_amount, 0),
                              'balance', coalesce(w.balance, 0));
  end if;

  select coalesce(sum(coalesce(b.fare_locked, 0)), 0) into v_total
  from bookings b where b.ride_id = p_ride and b.status::text in ('accepted', 'completed');
  v_total := coalesce(r.total_collect, v_total);
  v_comm  := round(v_total * v_rate / 100, 2);
  v_code  := 'NX-' || upper(left(replace(p_ride::text, '-', ''), 8));

  w := nx_wallet_row(r.driver_id);
  if v_comm > 0 then
    update driver_wallets
    set balance          = balance - v_comm,
        commission_total = commission_total + v_comm,
        earned_total     = earned_total + (v_total - v_comm),
        updated_at       = now()
    where driver_id = r.driver_id
    returning * into w;

    insert into wallet_transactions (driver_id, kind, amount, status, ride_id, collected, rate, balance_after, reason)
    values (r.driver_id, 'commission', v_comm, 'done', p_ride, v_total, v_rate, w.balance,
            case when p_auto then 'auto' end)
    returning id into v_tx;
  end if;

  update rides
  set commission_amount  = v_comm,
      commission         = v_comm,
      commission_status  = case when p_auto then 'auto_paid' else 'paid' end,
      commission_paid_at = now()
  where id = p_ride;

  begin
    perform log_activity('wallet',
      case when p_auto then 'Commission deducted automatically ' else 'Commission paid ' end
      || nx_money(v_comm) || ' (' || trim(to_char(v_rate, 'FM990.##')) || '% of ' || nx_money(v_total) || ') · '
      || v_code || ' · ' || coalesce(nx_first_name(r.driver_id), 'Driver'),
      'ride', p_ride::text,
      jsonb_build_object('collected', v_total, 'commission', v_comm, 'balance_after', w.balance,
                         'auto', p_auto),
      case when p_auto then 'system' else 'driver' end);
  exception when others then null;
  end;

  if p_auto and v_comm > 0 then
    begin
      perform nx_notify(r.driver_id, nx_money(v_comm) || ' Commission Deducted Automatically',
        'Commission for ' || v_code || ' was deducted 24 hours after End Trip. Balance: '
        || nx_money(w.balance) || '.', 'wallet', null);
      perform nx_push(array[r.driver_id], nx_money(v_comm) || ' Commission Deducted Automatically',
        'Commission for ' || v_code || ' was deducted 24 hours after End Trip. Balance: '
        || nx_money(w.balance) || '.', 'wallet_commission', 'reminders', 'wallet', null, false, 'android');
    exception when others then
      raise warning 'commission notify: %', sqlerrm;
    end;
  end if;

  perform nx_wallet_low_push(r.driver_id);
  return jsonb_build_object('status', case when p_auto then 'auto_paid' else 'paid' end,
                            'amount', v_comm, 'total', v_total, 'balance', w.balance);
end $$;
revoke all on function public.nx_charge_ride_commission(uuid, boolean) from public, anon, authenticated;


-- 4. Driver: "Confirm & Pay Commission" --------------------------------------
create or replace function public.pay_ride_commission(p_ride_id uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  r      rides%rowtype;
  v_left int;
begin
  select * into r from rides where id = p_ride_id;
  if not found or r.driver_id <> auth.uid() then
    raise exception using message = 'This ride could not be found.', hint = 'nexride_user';
  end if;
  if coalesce(r.trip_status, '') <> 'completed' and coalesce(r.status::text, '') <> 'completed' then
    raise exception using message = 'End the Trip first.', hint = 'nexride_user';
  end if;
  if r.commission_status in ('paid', 'auto_paid') then
    return jsonb_build_object('status', 'already_paid', 'amount', coalesce(r.commission_amount, 0),
      'balance', coalesce((select balance from driver_wallets where driver_id = r.driver_id), 0));
  end if;

  select count(*) into v_left
  from bookings b
  where b.ride_id = p_ride_id and b.status::text in ('accepted', 'completed')
    and coalesce(b.payment_status::text, '') <> 'confirmed';
  if v_left > 0 then
    raise exception using message = 'Not All Payments Confirmed', hint = 'nexride_user';
  end if;

  return nx_charge_ride_commission(p_ride_id, false);
end $$;
revoke all on function public.pay_ride_commission(uuid) from public, anon;
grant execute on function public.pay_ride_commission(uuid) to authenticated;


-- 5. 24 hours after End Trip: automatic deduction ------------------------------
create or replace function public.auto_pay_commissions()
returns integer
language plpgsql security definer set search_path = public
as $$
declare
  v record;
  n int := 0;
begin
  for v in
    select id from rides
    where (trip_status = 'completed' or status::text = 'completed')
      and coalesce(commission_status, 'pending') = 'pending'
      and coalesce(ended_at, completed_at) < now() - interval '24 hours'
    order by coalesce(ended_at, completed_at)
  loop
    begin
      perform nx_charge_ride_commission(v.id, true);
      n := n + 1;
    exception when others then
      raise warning 'auto commission %: %', v.id, sqlerrm;
    end;
  end loop;
  return n;
end $$;
revoke all on function public.auto_pay_commissions() from public, anon, authenticated;

do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'nexride-auto-commission';
    perform cron.schedule('nexride-auto-commission', '7 * * * *', 'select public.auto_pay_commissions()');
  else
    raise notice 'pg_cron is not enabled: run select public.auto_pay_commissions(); every hour.';
  end if;
end $$;


-- 6. Driver Wallet history: "Commission · <Booking ID>" + Auto tag ------------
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
               t.balance_after, t.collected, t.rate, t.ride_id,
               case when t.ride_id is not null then nx_ride_route(t.ride_id) end as route,
               case when t.ride_id is not null
                    then 'NX-' || upper(left(replace(t.ride_id::text, '-', ''), 8)) end as code,
               (t.kind = 'commission' and t.reason = 'auto') as auto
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


-- 7. Admin Wallet KPIs: + commission pending / auto paid ----------------------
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
    'commission_pending_count',  (select count(*) from rides
                       where (trip_status = 'completed' or status::text = 'completed')
                         and commission_status = 'pending'),
    'commission_pending_amount', (select coalesce(sum(commission_amount), 0) from rides
                       where (trip_status = 'completed' or status::text = 'completed')
                         and commission_status = 'pending'),
    'commission_auto_week', (select count(*) from rides
                       where commission_status = 'auto_paid' and commission_paid_at >= v_week),
    'low_wallets',    (select count(*) from driver_wallets w join profiles p on p.id = w.driver_id
                       where coalesce(p.is_verified_driver, false) and w.balance < nx_min_wallet())
  );
end $$;
revoke all on function public.admin_wallet_kpis() from public, anon;
grant execute on function public.admin_wallet_kpis() to authenticated;

notify pgrst, 'reload schema';

-- Check:
--   3 Passengers RM 3.50 (Trip Total RM 10.50): confirm 2 ->
--     select public.pay_ride_commission('<ride>');   -> error 'Not All Payments Confirmed'
--   confirm the 3rd -> select public.pay_ride_commission('<ride>');
--     -> {"status":"paid","amount":1.05,...}; again -> {"status":"already_paid"} (no 2nd deduction)
--   Auto: update rides set ended_at = now() - interval '25 hours' where id = '<pending ride>';
--         select public.auto_pay_commissions();   -> 1, ride commission_status = 'auto_paid'
--   select commission_status, commission_amount, commission_paid_at, ended_at from rides where id = '<ride>';
--   select kind, amount, reason, balance_after from wallet_transactions where ride_id = '<ride>';
