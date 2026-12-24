-- ===========================================================================
-- NexRide, item 52 · Part 2: PAYMENT DURING THE TRIP + REMINDERS
--
--   Passengers pay the Driver during the trip (Start → End).
--   Still unpaid at End Trip → push "Pay RM x to <driver> now"
--   +30 min → 2nd reminder · +1 hour → 3rd reminder
--   +2 hours → payment_status 'overdue': the passenger can't book new rides
--              until paid; the driver can "Report Payment Issue".
--   Reminders run in the EXISTING cron job (expire_stale_items → the tick
--   in 2026_12_24_j_cron_tick.sql). Every overdue is in the activity log.
--
--   New columns: bookings.pay_reminders (how many sent), bookings.overdue_at
--   New status value: payment_status 'overdue'
--
-- Needs Part 1. Run once in the SQL Editor. Safe to run again.
-- ===========================================================================

alter table public.bookings add column if not exists pay_reminders integer not null default 0;
alter table public.bookings add column if not exists overdue_at    timestamptz;

select public.nx_allow_value('bookings', 'payment_status', 'overdue');


-- ===========================================================================
-- 1. Unpaid at End Trip → first reminder (trigger on rides)
-- ===========================================================================
create or replace function public.nx_trip_pay_reminder()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  b      record;
  v_name text := coalesce(nx_first_name(new.driver_id), 'your driver');
  v_body text;
begin
  if new.trip_status is distinct from 'completed' or old.trip_status = 'completed' then
    return new;
  end if;

  for b in
    select id, passenger_id, coalesce(fare_locked, new.fare) as amount
    from bookings
    where ride_id = new.id
      and status::text in ('accepted', 'completed')
      and coalesce(payment_status::text, 'unpaid') = 'unpaid'
  loop
    v_body := 'Pay RM ' || to_char(b.amount, 'FM999990.00') || ' to ' || v_name
              || ' now. Tap to pay by DuitNow QR or Cash.';
    begin
      perform nx_notify(b.passenger_id, 'Pay RM ' || to_char(b.amount, 'FM999990.00') || ' to ' || v_name || ' now',
                        v_body, 'payment_reminder', b.id);
      perform nx_push(array[b.passenger_id],
                      'Pay RM ' || to_char(b.amount, 'FM999990.00') || ' to ' || v_name || ' now',
                      v_body, 'payment_reminder', 'booking', 'arrived', b.id::text, false, 'android');
    exception when others then
      raise warning 'pay reminder push failed: %', sqlerrm;
    end;
    update bookings set pay_reminders = greatest(pay_reminders, 1) where id = b.id;
  end loop;
  return new;
exception when others then
  raise warning 'nx_trip_pay_reminder: %', sqlerrm;   -- never block End Trip
  return new;
end $$;

drop trigger if exists nx_trip_pay_reminder on public.rides;
create trigger nx_trip_pay_reminder
  after update of trip_status on public.rides
  for each row execute function public.nx_trip_pay_reminder();


-- ===========================================================================
-- 2. The reminder tick (called every few minutes by the cron job)
-- ===========================================================================
create or replace function public.nx_payment_tick()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  b         record;
  v_name    text;
  v_amt     text;
  v_sent    int := 0;
  v_overdue int := 0;
begin
  for b in
    select bk.id, bk.passenger_id, bk.pay_reminders, r.driver_id,
           coalesce(bk.fare_locked, r.fare) as amount,
           coalesce(r.completed_at, now()) as done_at
    from bookings bk
    join rides r on r.id = bk.ride_id
    where r.trip_status = 'completed'
      and bk.status::text in ('accepted', 'completed')
      and coalesce(bk.payment_status::text, 'unpaid') = 'unpaid'
      and r.completed_at > now() - interval '3 days'
  loop
    v_name := coalesce(nx_first_name(b.driver_id), 'your driver');
    v_amt  := 'RM ' || to_char(b.amount, 'FM999990.00');

    if now() >= b.done_at + interval '2 hours' then
      update bookings set payment_status = 'overdue', overdue_at = now(), pay_reminders = 4
      where id = b.id;
      v_overdue := v_overdue + 1;
      begin
        perform nx_notify(b.passenger_id, 'Payment Overdue',
          'Your ' || v_amt || ' to ' || v_name || ' is overdue. You can''t book new rides until you pay.',
          'payment_overdue', b.id);
        perform nx_push(array[b.passenger_id], 'Payment Overdue',
          'Your ' || v_amt || ' to ' || v_name || ' is overdue. Pay now to keep booking rides.',
          'payment_overdue', 'booking', 'arrived', b.id::text, false, 'android');
        perform nx_notify(b.driver_id, 'Passenger Payment Overdue',
          coalesce(nx_first_name(b.passenger_id), 'A passenger') || ' has not paid ' || v_amt
          || '. You can Report Payment Issue in Trip Completed.', 'payment_overdue', b.id);
        perform log_activity('payment',
          'Payment overdue: ' || coalesce(nx_first_name(b.passenger_id), 'Passenger') || ' owes '
          || v_amt || ' to ' || v_name, 'booking', b.id::text,
          jsonb_build_object('amount', b.amount, 'passenger_id', b.passenger_id, 'driver_id', b.driver_id));
      exception when others then
        raise warning 'overdue notify failed: %', sqlerrm;
      end;

    elsif (b.pay_reminders < 2 and now() >= b.done_at + interval '30 minutes')
       or (b.pay_reminders < 3 and now() >= b.done_at + interval '1 hour') then
      update bookings
      set pay_reminders = case when now() >= b.done_at + interval '1 hour' then 3 else 2 end
      where id = b.id;
      v_sent := v_sent + 1;
      begin
        perform nx_push(array[b.passenger_id], 'Pay ' || v_amt || ' to ' || v_name || ' now',
          case when now() >= b.done_at + interval '1 hour'
               then 'Last reminder: unpaid fares become Overdue after 2 hours.'
               else 'Your trip has ended. Tap to pay by DuitNow QR or Cash.' end,
          'payment_reminder', 'booking', 'arrived', b.id::text, false, 'android');
      exception when others then
        raise warning 'reminder push failed: %', sqlerrm;
      end;
    end if;
  end loop;

  return jsonb_build_object('pay_reminders_sent', v_sent, 'payments_overdue', v_overdue);
end $$;

revoke all on function public.nx_payment_tick() from public, anon, authenticated;


-- ===========================================================================
-- 3. Overdue → can't book. Checked on every new booking (server side).
-- ===========================================================================
create or replace function public.nx_unpaid_driver_name(p_user uuid)
returns text
language sql stable security definer set search_path = public
as $$
  select coalesce(nx_first_name(r.driver_id), 'your driver')
  from bookings b join rides r on r.id = b.ride_id
  where b.passenger_id = p_user and b.payment_status::text = 'overdue'
  order by b.overdue_at nulls last
  limit 1;
$$;

revoke all on function public.nx_unpaid_driver_name(uuid) from public, anon, authenticated;

create or replace function public.nx_bookings_overdue_check()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_driver text := nx_unpaid_driver_name(new.passenger_id);
begin
  if v_driver is not null then
    raise exception using
      message = 'You have an unpaid fare. Pay ' || v_driver || ' first.',
      hint = 'nexride_user';
  end if;
  return new;
end $$;

drop trigger if exists nx_bookings_overdue_check on public.bookings;
create trigger nx_bookings_overdue_check
  before insert on public.bookings
  for each row execute function public.nx_bookings_overdue_check();


-- ===========================================================================
-- 4. mark_booking_paid: now also allowed from 'overdue'
--    (same parameters the app already sends)
-- ===========================================================================
do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as sig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'mark_booking_paid'
  loop
    execute 'drop function ' || f.sig;
  end loop;
end $$;

create or replace function public.mark_booking_paid(
  p_booking_id uuid,
  p_method     text,
  p_proof_path text default null
)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  b      record;
  v_amt  text;
  v_body text;
begin
  select bk.*, r.driver_id, coalesce(bk.fare_locked, r.fare) as amount
  into b
  from bookings bk join rides r on r.id = bk.ride_id
  where bk.id = p_booking_id
  for update of bk;
  if not found or b.passenger_id is distinct from auth.uid() then
    raise exception using message = 'This booking could not be found.', hint = 'nexride_user';
  end if;
  if b.status::text not in ('accepted', 'completed') then
    raise exception using message = 'This booking is not active.', hint = 'nexride_user';
  end if;
  if coalesce(b.payment_status::text, 'unpaid') not in ('unpaid', 'disputed', 'overdue') then
    raise exception using message = 'This fare is already marked as paid.', hint = 'nexride_user';
  end if;
  if p_method not in ('duitnow_qr', 'cash') then
    raise exception using message = 'Choose DuitNow QR or Cash.', hint = 'nexride_user';
  end if;

  execute format(
    'update public.bookings set payment_status = %L, payment_method = %L, '
    || 'payment_proof_path = coalesce(%L, payment_proof_path), paid_marked_at = now() where id = %L',
    'rider_marked_paid', p_method, p_proof_path, p_booking_id);

  v_amt  := 'RM ' || to_char(b.amount, 'FM999990.00');
  v_body := coalesce(nx_first_name(b.passenger_id), 'A passenger') || ' paid ' || v_amt
            || case when p_method = 'cash' then ' in Cash' else ' by DuitNow QR' end
            || '. Tap to confirm you received it.';
  begin
    perform nx_notify(b.driver_id, 'Payment Marked as Paid', v_body, 'payment', b.id);
    perform nx_push(array[b.driver_id], 'Payment Marked as Paid', v_body,
                    'payment_marked', 'booking', 'confirm_payments', b.ride_id::text, false, 'android');
  exception when others then
    raise warning 'mark paid notify failed: %', sqlerrm;
  end;
  begin
    perform log_activity('payment', 'Marked ' || v_amt || ' as paid to '
                         || coalesce(nx_first_name(b.driver_id), 'Driver'), 'booking', b.id::text,
                         jsonb_build_object('method', p_method, 'was', b.payment_status::text));
  exception when others then null;
  end;
end $$;

revoke all on function public.mark_booking_paid(uuid, text, text) from public, anon;
grant execute on function public.mark_booking_paid(uuid, text, text) to authenticated;


-- ===========================================================================
-- 5. report_payment_issue: driver reports an overdue (or unpaid) fare
--    → payment_status 'disputed' (admin gets "Payment not received"), a
--    payment report for the admin, and an activity log row.
-- ===========================================================================
create or replace function public.report_payment_issue(p_booking uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  b record;
begin
  select bk.*, r.driver_id, coalesce(bk.fare_locked, r.fare) as amount
  into b
  from bookings bk join rides r on r.id = bk.ride_id
  where bk.id = p_booking;
  if not found or b.driver_id is distinct from auth.uid() then
    raise exception using message = 'Only the driver of this ride can report this.', hint = 'nexride_user';
  end if;
  if coalesce(b.payment_status::text, 'unpaid') not in ('unpaid', 'overdue') then
    raise exception using message = 'This fare is not unpaid any more. Pull down to refresh.', hint = 'nexride_user';
  end if;

  update bookings set payment_status = 'disputed' where id = p_booking;

  begin
    insert into reports (reporter_id, reported_user_id, ride_id, booking_id, category, details)
    values (auth.uid(), b.passenger_id, b.ride_id, b.id, 'payment',
            'Overdue fare: RM ' || to_char(b.amount, 'FM999990.00') || ' not paid after the trip.');
  exception when others then
    raise warning 'payment report insert failed: %', sqlerrm;
  end;

  perform log_activity('payment',
    'Reported payment issue: ' || coalesce(nx_first_name(b.passenger_id), 'Passenger')
    || ' did not pay RM ' || to_char(b.amount, 'FM999990.00'), 'booking', b.id::text,
    jsonb_build_object('amount', b.amount, 'passenger_id', b.passenger_id));
end $$;

revoke all on function public.report_payment_issue(uuid) from public, anon;
grant execute on function public.report_payment_issue(uuid) to authenticated;

notify pgrst, 'reload schema';
