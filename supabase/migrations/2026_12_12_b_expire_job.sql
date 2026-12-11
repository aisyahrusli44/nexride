-- ===========================================================================
-- NexRide, 12 Dec 2026 — PART B (item 21). Run AFTER part A.
--
--   1. expire_stale_items(): applies rules a–d in one transaction and
--      sends the notifications
--   2. pg_cron: runs it every 5 minutes
--   3. How to test
--
-- Times are Malaysia time (Asia/Kuala_Lumpur). Rides, bookings and requests
-- that are started, completed or already cancelled are never touched.
-- ===========================================================================


-- "11 Dec, 5:30 PM" in Malaysia time.
create or replace function public.nx_kl_time(t timestamptz)
returns text
language sql immutable
as $$
  select to_char(t at time zone 'Asia/Kuala_Lumpur', 'FMDD Mon, FMHH12:MI AM');
$$;

-- One notification. If notifications.type only allows some values, it is
-- saved without a type instead of failing the whole job.
create or replace function public.nx_notify(
  p_user uuid, p_title text, p_message text, p_type text, p_booking uuid
)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  begin
    insert into notifications (user_id, title, message, type, booking_id)
    values (p_user, p_title, p_message, p_type, p_booking);
  exception when check_violation or invalid_text_representation then
    insert into notifications (user_id, title, message, booking_id)
    values (p_user, p_title, p_message, p_booking);
  end;
end;
$$;


-- ===========================================================================
-- 1. expire_stale_items()
-- ===========================================================================
create or replace function public.expire_stale_items()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  rec record;
  p record;
  n_a int := 0;  -- pending bookings expired
  n_b int := 0;  -- ride requests expired
  n_c int := 0;  -- rides expired (no one booked)
  n_d int := 0;  -- rides cancelled (didn't start)
begin
  -- a) Booking request still pending when the ride has left -> expired.
  for rec in
    update bookings b
    set status = 'expired', cancel_reason = 'driver_no_response'
    from rides r
    where b.ride_id = r.id
      and b.status = 'pending'
      and r.departure_time < now()
    returning b.id, b.passenger_id, r.pickup_location, r.destination, r.departure_time
  loop
    perform nx_notify(
      rec.passenger_id,
      'Request expired',
      format('Your request for %s → %s (%s) expired. The driver didn''t respond in time.',
             rec.pickup_location, rec.destination, nx_kl_time(rec.departure_time)),
      'booking_expired',
      rec.id
    );
    n_a := n_a + 1;
  end loop;

  -- b) Ride request still open when its time has passed -> expired.
  for rec in
    update ride_requests q
    set status = 'expired'
    where q.status = 'open'
      and ((q.travel_date + q.departure_time) at time zone 'Asia/Kuala_Lumpur') < now()
    returning q.id, q.passenger_id, q.pickup_location_id, q.destination_location_id,
              ((q.travel_date + q.departure_time) at time zone 'Asia/Kuala_Lumpur') as at
  loop
    perform nx_notify(
      rec.passenger_id,
      'Ride request expired',
      format('Your ride request for %s → %s (%s) expired. No driver offered this ride.',
             coalesce((select location_name from campus_locations where id = rec.pickup_location_id), 'Pickup'),
             coalesce((select location_name from campus_locations where id = rec.destination_location_id), 'Destination'),
             nx_kl_time(rec.at)),
      'request_expired',
      null
    );
    n_b := n_b + 1;
  end loop;

  -- c) Ride with no accepted passengers, not started, 30 min after
  --    departure -> expired.
  for rec in
    update rides r
    set status = 'expired'
    where r.status in ('available', 'full')
      and r.started_at is null
      and r.completed_at is null
      and r.departure_time + interval '30 minutes' < now()
      and not exists (
        select 1 from bookings b where b.ride_id = r.id and b.status = 'accepted'
      )
    returning r.id, r.driver_id, r.pickup_location, r.destination, r.departure_time
  loop
    perform nx_notify(
      rec.driver_id,
      'Ride expired',
      format('Your ride %s → %s (%s) expired because no one booked it.',
             rec.pickup_location, rec.destination, nx_kl_time(rec.departure_time)),
      'ride_expired',
      null
    );
    n_c := n_c + 1;
  end loop;

  -- d) Ride with accepted passengers that never started, 1 hour after
  --    departure -> cancelled; its accepted/pending bookings -> cancelled.
  for rec in
    update rides r
    set status = 'cancelled', cancel_reason = 'auto_not_started'
    where r.status in ('available', 'full')
      and r.started_at is null
      and r.completed_at is null
      and r.departure_time + interval '1 hour' < now()
      and exists (
        select 1 from bookings b where b.ride_id = r.id and b.status = 'accepted'
      )
    returning r.id, r.driver_id, r.pickup_location, r.destination, r.departure_time
  loop
    perform nx_notify(
      rec.driver_id,
      'Ride cancelled',
      format('Your ride %s → %s (%s) was cancelled automatically because it didn''t start.',
             rec.pickup_location, rec.destination, nx_kl_time(rec.departure_time)),
      'ride_cancelled',
      null
    );
    for p in
      update bookings b
      set status = 'cancelled', cancel_reason = 'auto_ride_not_started'
      where b.ride_id = rec.id and b.status in ('accepted', 'pending')
      returning b.id, b.passenger_id
    loop
      perform nx_notify(
        p.passenger_id,
        'Ride cancelled',
        format('Your ride %s → %s (%s) was cancelled automatically because it didn''t start.',
               rec.pickup_location, rec.destination, nx_kl_time(rec.departure_time)),
        'ride_cancelled',
        p.id
      );
    end loop;
    n_d := n_d + 1;
  end loop;

  return jsonb_build_object(
    'bookings_expired', n_a,
    'requests_expired', n_b,
    'rides_expired', n_c,
    'rides_cancelled', n_d,
    'ran_at', nx_kl_time(now())
  );
end;
$$;

-- Only the database (pg_cron) and you in the SQL Editor run it.
revoke all on function public.expire_stale_items() from public, anon, authenticated;
revoke all on function public.nx_notify(uuid, text, text, text, uuid) from public, anon, authenticated;


-- ===========================================================================
-- 2. pg_cron: every 5 minutes
--    (or turn on pg_cron in Dashboard → Database → Extensions first)
-- ===========================================================================
create extension if not exists pg_cron with schema pg_catalog;

select cron.unschedule(jobid) from cron.job where jobname = 'nexride-expire-stale';

select cron.schedule(
  'nexride-expire-stale',
  '*/5 * * * *',
  $$select public.expire_stale_items();$$
);

-- Check the job and its last runs:
-- select jobid, jobname, schedule, active from cron.job;
-- select status, return_message, start_time from cron.job_run_details
-- order by start_time desc limit 10;


-- ===========================================================================
-- 3. How to test (use your own test rides; put the real ids in <...>)
-- ===========================================================================
-- a) Pending booking expires:
--    Book a ride from a passenger account (leave it pending), then:
--    update public.rides set departure_time = now() - interval '2 minutes' where id = '<ride id>';
--    select public.expire_stale_items();
--    select status, cancel_reason from public.bookings where ride_id = '<ride id>';  -- expired
--
-- b) Ride request expires:
--    update public.ride_requests set travel_date = current_date - 1 where id = '<request id>';
--    select public.expire_stale_items();
--    select status from public.ride_requests where id = '<request id>';  -- expired
--
-- c) Ride with no bookings expires:
--    update public.rides set departure_time = now() - interval '31 minutes' where id = '<ride id>';
--    select public.expire_stale_items();
--    select status from public.rides where id = '<ride id>';  -- expired
--
-- d) Ride with an accepted passenger that never started:
--    update public.rides set departure_time = now() - interval '61 minutes' where id = '<ride id>';
--    select public.expire_stale_items();
--    select status, cancel_reason from public.rides where id = '<ride id>';         -- cancelled, auto_not_started
--    select status, cancel_reason from public.bookings where ride_id = '<ride id>'; -- cancelled, auto_ride_not_started
--
-- Notifications sent:
--    select user_id, title, message, created_at from public.notifications
--    order by created_at desc limit 10;
--
-- Smart Demand: if it counts only status = 'open' requests, expired ones
-- drop out by themselves. Check with:
--    select pg_get_functiondef('public.demand_today'::regproc);
