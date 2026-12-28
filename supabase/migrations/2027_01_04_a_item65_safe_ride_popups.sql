-- ===========================================================================
-- Item 65 – Safe Ride (gender) rules: popups + clearer special case
-- Safe to run again.
--
-- Already in place (kept):
--   · Female Driver: Female Passengers only. Women-Only rides hidden from men.
--   · Male Driver + one Female Passenger: "Waiting for 2nd Female Passenger"
--     (bookings.gender_wait). A male Passenger never satisfies the rule.
--   · Start Trip while she is still Waiting → her booking is cancelled for
--     free and she is told (nx_gender_free_cancel).
--   · Special case: once confirmed (2+ Female Passengers) she stays confirmed;
--     a cancel that leaves 1 male + 1 female creates a Safety Alert for Admin.
-- New here:
--   2b. Male Driver with only 1 Seat: a Female Passenger can't book.
--   2c. A Female Passenger is Waiting and only 1 Seat is left: that seat is
--       reserved for a Female Passenger.
--   1.  She starts Waiting → push to her and to the Driver.
--   2a. A male Passenger joins while she is Waiting → push to her and Driver.
--   4.  Special-case Safety Alert → push to her and to the Driver.
-- ===========================================================================

-- 1. Booking check (runs before a booking becomes pending / accepted) -------
create or replace function public.nx_gender_block(p_ride uuid, p_passenger uuid)
returns text
language plpgsql stable security definer set search_path = public
as $$
declare
  v_driver  uuid;
  v_women   boolean;
  v_offered int;
  v_taken   int;
  dg text;
  pg text;
begin
  select driver_id, coalesce(women_only, false), seats_offered
    into v_driver, v_women, v_offered
  from rides where id = p_ride;
  if v_driver is null then return null; end if;
  pg := nx_gender_of(p_passenger);
  dg := nx_gender_of(v_driver);
  if pg = '' then
    return 'Please complete your profile (Gender) first.';
  end if;
  if (v_women or dg = 'female') and pg <> 'female' then
    return 'This ride is for Female passengers only.';
  end if;

  if dg = 'male' then
    -- 2b. One seat only: she would always be alone with the Driver.
    if pg = 'female' and coalesce(v_offered, 4) <= 1 then
      return 'Safe Ride Rule: This Ride Has Only 1 Seat.';
    end if;
    -- 2c. Last seat is kept for a 2nd Female Passenger.
    if pg = 'male' and exists (
         select 1 from bookings
         where ride_id = p_ride and status::text = 'accepted' and gender_wait
           and passenger_id <> p_passenger) then
      select count(*) into v_taken from bookings
      where ride_id = p_ride and status::text = 'accepted' and passenger_id <> p_passenger;
      if coalesce(v_offered, 4) - v_taken <= 1 then
        return 'The Last Seat Is Reserved For A Female Passenger (Safe Ride Rule).';
      end if;
    end if;
  end if;
  return null;
end $$;
revoke all on function public.nx_gender_block(uuid, uuid) from public, anon, authenticated;

-- 2. Pushes for rules 1 and 2a ---------------------------------------------
create or replace function public._nx_bookings_safe_ride_notify()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  r      rides%rowtype;
  w      record;
  v_her  text;
  v_msg  text;
begin
  select * into r from rides where id = new.ride_id;
  if not found or nx_gender_of(r.driver_id) <> 'male' then return null; end if;
  if coalesce(r.trip_status::text, 'scheduled') in ('started', 'completed', 'cancelled', 'expired') then
    return null;
  end if;

  -- Rule 1: she has just started Waiting for a 2nd Female Passenger.
  if tg_op = 'UPDATE' and new.gender_wait and not coalesce(old.gender_wait, false)
     and new.status::text = 'accepted' then
    v_her := coalesce((select nullif(btrim(full_name), '') from profiles where id = new.passenger_id),
                      'A Female Passenger');
    v_msg := 'Safe Ride Rule: This Driver Is Male. Your Booking Will Be Confirmed When Another '
          || 'Female Passenger Joins. If No One Joins Before Start Trip, Your Booking Is Cancelled For Free.';
    begin
      perform nx_notify(new.passenger_id, 'Safe Ride Rule', v_msg, 'gender_wait', new.id);
      perform nx_push(array[new.passenger_id], 'Safe Ride Rule', v_msg,
                      'gender_wait', 'booking', 'bookings', new.id::text, false, null);
      v_msg := 'Safe Ride Rule: ' || v_her || ' Is Waiting For A 2nd Female Passenger Before Her Booking Is Confirmed.';
      perform nx_notify(r.driver_id, 'Safe Ride Rule', v_msg, 'gender_wait', new.id);
      perform nx_push(array[r.driver_id], 'Safe Ride Rule', v_msg,
                      'gender_wait', 'booking', 'driver_ride', r.id::text, false, null);
    exception when others then
      raise warning 'safe ride notify (wait): %', sqlerrm;
    end;
    return null;
  end if;

  -- Rule 2a: a male Passenger was accepted while she is still Waiting.
  if new.status::text = 'accepted'
     and (tg_op = 'INSERT' or old.status::text is distinct from 'accepted')
     and nx_gender_of(new.passenger_id) = 'male' then
    for w in
      select id, passenger_id from bookings
      where ride_id = r.id and status::text = 'accepted' and gender_wait and id <> new.id
    loop
      v_her := coalesce((select nullif(btrim(full_name), '') from profiles where id = w.passenger_id),
                        'The Female Passenger');
      begin
        v_msg := 'A Male Passenger Has Joined. You Are Still Waiting For A 2nd Female Passenger '
              || 'Before Your Booking Is Confirmed.';
        perform nx_notify(w.passenger_id, 'Safe Ride Rule', v_msg, 'gender_wait', w.id);
        perform nx_push(array[w.passenger_id], 'Safe Ride Rule', v_msg,
                        'gender_wait', 'booking', 'bookings', w.id::text, false, null);
        v_msg := 'A Male Passenger Has Joined. ' || v_her || ' Is Still Waiting For A 2nd Female Passenger.';
        perform nx_notify(r.driver_id, 'Safe Ride Rule', v_msg, 'gender_wait', w.id);
        perform nx_push(array[r.driver_id], 'Safe Ride Rule', v_msg,
                        'gender_wait', 'booking', 'driver_ride', r.id::text, false, null);
      exception when others then
        raise warning 'safe ride notify (male joined): %', sqlerrm;
      end;
    end loop;
  end if;
  return null;
exception when others then
  raise warning '_nx_bookings_safe_ride_notify: %', sqlerrm;   -- never blocks a booking
  return null;
end $$;

-- Name sorts after nx_bookings_gender_sync, so gender_wait is already set.
drop trigger if exists nx_bookings_safe_ride_notify on public.bookings;
create trigger nx_bookings_safe_ride_notify
  after insert or update of status, gender_wait on public.bookings
  for each row execute function public._nx_bookings_safe_ride_notify();

-- 3. Special case: Safety Alert + push to her and to the Driver -------------
create or replace function public._nx_bookings_safety_alert()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_old   bookings%rowtype;
  r       rides%rowtype;
  v_left  record;
  v_n     int;
  dg      text;
  pg      text;
  v_id    uuid;
  v_who   text;
  v_when  text;
  v_st    text := 'removed';
  v_msg   text := 'Another Passenger Cancelled. You Can Continue This Trip. '
               || 'NexRide Admin Has Been Notified For Your Safety.';
begin
  v_old := old;
  -- Only an accepted Passenger leaving the ride.
  if v_old.status::text <> 'accepted' then return null; end if;
  if tg_op = 'UPDATE' then
    v_st := new.status::text;
    if v_st = 'accepted' then return null; end if;
  end if;

  select * into r from rides where id = v_old.ride_id;
  if not found then return null; end if;
  if coalesce(r.trip_status::text, 'scheduled') in ('completed', 'cancelled', 'expired')
     or r.status::text in ('cancelled', 'completed', 'expired') then
    return null;
  end if;

  select count(*) into v_n from bookings
  where ride_id = r.id and status::text = 'accepted';
  if v_n <> 1 then return null; end if;

  select id, passenger_id, gender_wait into v_left from bookings
  where ride_id = r.id and status::text = 'accepted' limit 1;

  dg := nx_gender_of(r.driver_id);
  pg := nx_gender_of(v_left.passenger_id);
  if dg = '' or pg = '' or dg = pg then return null; end if;
  -- Still "Waiting for 2nd Female Passenger": the joining rule handles it.
  if coalesce(v_left.gender_wait, false) then return null; end if;

  insert into safety_alerts (ride_id, driver_id, passenger_id, cancelled_booking_id,
                             cancelled_passenger_id, cancel_status, driver_gender,
                             passenger_gender, pickup, destination, departure_time)
  values (r.id, r.driver_id, v_left.passenger_id, v_old.id, v_old.passenger_id,
          v_st,
          dg, pg, r.pickup_location, r.destination, r.departure_time)
  on conflict (cancelled_booking_id) do nothing
  returning id into v_id;
  if v_id is null then return null; end if;

  begin
    v_who  := coalesce((select nullif(btrim(full_name), '') from profiles where id = v_old.passenger_id), 'A Passenger');
    v_when := to_char(r.departure_time at time zone 'Asia/Kuala_Lumpur', 'DD Mon, HH12:MI AM');
    insert into admin_notifications (type, title, body, link, urgent)
    values ('safety', 'Safety Alert: 1 Male + 1 Female in Car',
            coalesce((select full_name from profiles where id = r.driver_id), 'Driver') || ' (Driver) + '
            || coalesce((select full_name from profiles where id = v_left.passenger_id), 'Passenger')
            || ' · ' || coalesce(r.pickup_location, '?') || ' → ' || coalesce(r.destination, '?')
            || ' · ' || coalesce(v_when, '') || ' · ' || v_who || ' cancelled',
            '/safety-alerts', true);
    perform log_activity('safety', 'Safety Alert: cancellation left 1 male + 1 female in the car',
      'ride', r.id::text,
      jsonb_build_object('alert_id', v_id, 'driver_id', r.driver_id,
                         'passenger_id', v_left.passenger_id,
                         'cancelled_passenger_id', v_old.passenger_id), 'system');
  exception when others then
    raise warning 'safety alert notify: %', sqlerrm;
  end;

  -- Item 65: tell the Passenger left in the car and the Driver.
  begin
    perform nx_notify(v_left.passenger_id, 'Safe Ride Rule', v_msg, 'safety_continue', v_left.id);
    perform nx_push(array[v_left.passenger_id], 'Safe Ride Rule', v_msg,
                    'safety_continue', 'booking', 'bookings', v_left.id::text, false, null);
    perform nx_notify(r.driver_id, 'Safe Ride Rule', v_msg, 'safety_continue', v_left.id);
    perform nx_push(array[r.driver_id], 'Safe Ride Rule', v_msg,
                    'safety_continue', 'booking', 'driver_ride', r.id::text, false, null);
  exception when others then
    raise warning 'safety alert push: %', sqlerrm;
  end;
  return null;
exception when others then
  raise warning '_nx_bookings_safety_alert: %', sqlerrm;   -- never blocks a cancel
  return null;
end $$;

-- 4. Ride Details: seats + waiting info for the app's popups ----------------
create or replace function public.ride_gender_info(p_ride uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  r rides%rowtype;
  v_f int;
begin
  select * into r from rides where id = p_ride;
  if not found then return null; end if;
  select count(*) into v_f from bookings b
  where b.ride_id = p_ride and b.status::text = 'accepted' and nx_gender_of(b.passenger_id) = 'female';
  return jsonb_build_object(
    'driver_gender', nx_gender_of(r.driver_id),
    'my_gender', nx_gender_of(auth.uid()),
    'female_passengers', v_f,
    'seats_offered', r.seats_offered,
    'someone_waiting', exists (select 1 from bookings where ride_id = p_ride
                               and status::text = 'accepted' and gender_wait),
    'booking_closes_at', r.departure_time - interval '10 minutes',
    'my_wait', exists (select 1 from bookings where ride_id = p_ride and passenger_id = auth.uid()
                       and status::text = 'accepted' and gender_wait)
  );
end $$;
revoke all on function public.ride_gender_info(uuid) from public, anon;
grant execute on function public.ride_gender_info(uuid) to authenticated;

-- 5. Driver Live Trip: who is still Waiting (for the Start Trip popup) ------
create or replace function public.ride_gender_waiting(p_ride uuid)
returns table (booking_id uuid, name text)
language sql stable security definer set search_path = public
as $$
  select b.id, coalesce(nullif(btrim(p.full_name), ''), 'Female Passenger')
  from bookings b
  join rides r on r.id = b.ride_id
  left join profiles p on p.id = b.passenger_id
  where b.ride_id = p_ride and r.driver_id = auth.uid()
    and b.status::text = 'accepted' and b.gender_wait
$$;
revoke all on function public.ride_gender_waiting(uuid) from public, anon;
grant execute on function public.ride_gender_waiting(uuid) to authenticated;

notify pgrst, 'reload schema';
