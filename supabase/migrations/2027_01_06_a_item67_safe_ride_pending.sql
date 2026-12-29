-- ===========================================================================
-- Item 67 – Safe Ride: a lone Female Passenger stays PENDING (Male Driver)
-- Safe to run again. Run after Item 65.
--
-- A. Lone Female Passenger on a Male Driver's ride
--   1. Her request stays pending (bookings.safe_ride_hold = true). The Driver
--      can't accept it until another Female Passenger requests the ride.
--   2. A 2nd Female Passenger requests → both can be accepted.
--   3. A male Passenger joining doesn't count (push to her + Driver).
--   4. 30 min before pickup (strict) / at I've Arrived (demo): still alone →
--      free cancel if another ride exists for her; else
--   5. she is asked "Continue With This Ride Or Cancel?" (alone_prompt_at).
--      Continue → Driver may accept her + Safety Alert for Admin.
--   Nobody is cancelled at Start Trip any more.
-- B. Fixes
--   6. Last seat reserved for a Female Passenger (pending woman, 1 seat left).
--   7. Male Driver with 1 seat: Male Passengers only.
--   8. Safety Alert at the moment a cancellation leaves 1 male Driver + 1
--      Female Passenger; backup at Start Trip.
-- ===========================================================================

-- 0. Columns ----------------------------------------------------------------
alter table public.bookings add column if not exists safe_ride_hold  boolean not null default false;
alter table public.bookings add column if not exists alone_prompt_at timestamptz;
alter table public.bookings add column if not exists alone_ok        boolean not null default false;
alter table public.rides    add column if not exists lone_check_at   timestamptz;

-- Accepted Passengers never "wait" any more (old flow).
update public.bookings set gender_wait = false where gender_wait;

-- 1. Other Female Passengers who booked or asked to join this ride ----------
create or replace function public.nx_female_others(p_ride uuid, p_passenger uuid)
returns int
language sql stable security definer set search_path = public
as $$
  select count(distinct x.pid)::int from (
    select b.passenger_id as pid from bookings b
    where b.ride_id = p_ride and b.status::text in ('pending', 'accepted')
    union
    select q.passenger_id from join_requests q
    where q.ride_id = p_ride and q.status = 'pending' and q.expires_at > now()
  ) x
  where x.pid is distinct from p_passenger and nx_gender_of(x.pid) = 'female'
$$;
revoke all on function public.nx_female_others(uuid, uuid) from public, anon, authenticated;

-- 2. Keep safe_ride_hold right ----------------------------------------------
create or replace function public.nx_gender_sync(p_ride uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_driver uuid;
  v_f int;
begin
  select driver_id into v_driver from rides where id = p_ride;
  if v_driver is null then return; end if;

  update bookings set gender_wait = false where ride_id = p_ride and gender_wait;

  if nx_gender_of(v_driver) = 'female' then
    update bookings set safe_ride_hold = false where ride_id = p_ride and safe_ride_hold;
    return;
  end if;

  -- Confirmed together: remember it (special case after a cancellation).
  select count(*) into v_f from bookings b
  where b.ride_id = p_ride and b.status::text = 'accepted' and nx_gender_of(b.passenger_id) = 'female';
  if v_f >= 2 then
    update bookings b set gender_confirmed = true
    where b.ride_id = p_ride and b.status::text = 'accepted'
      and nx_gender_of(b.passenger_id) = 'female' and not b.gender_confirmed;
  end if;

  -- Pending Female Passenger with no other Female Passenger → on hold.
  update bookings b
  set safe_ride_hold = (not b.alone_ok and nx_female_others(p_ride, b.passenger_id) = 0)
  where b.ride_id = p_ride and b.status::text = 'pending'
    and nx_gender_of(b.passenger_id) = 'female'
    and b.safe_ride_hold is distinct from (not b.alone_ok and nx_female_others(p_ride, b.passenger_id) = 0);

  update bookings b set safe_ride_hold = false
  where b.ride_id = p_ride and b.safe_ride_hold
    and (b.status::text <> 'pending' or nx_gender_of(b.passenger_id) <> 'female');
end $$;
revoke all on function public.nx_gender_sync(uuid) from public, anon, authenticated;

-- Join requests count too (a 2nd Female Passenger asking to join).
create or replace function public._nx_join_requests_gender_sync()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  perform nx_gender_sync(coalesce(new.ride_id, old.ride_id));
  return null;
exception when others then
  raise warning 'join request gender sync: %', sqlerrm;
  return null;
end $$;
drop trigger if exists nx_join_requests_gender_sync on public.join_requests;
create trigger nx_join_requests_gender_sync
  after insert or delete or update of status on public.join_requests
  for each row execute function public._nx_join_requests_gender_sync();

-- 3. Labels + red messages (rules 6 and 7) ----------------------------------
create or replace function public.nx_safe_label(p_ride uuid, p_user uuid)
returns text
language plpgsql stable security definer set search_path = public
as $$
declare
  r       rides%rowtype;
  ug      text := nx_gender_of(p_user);
  v_taken int;
begin
  select * into r from rides where id = p_ride;
  if not found or nx_gender_of(r.driver_id) <> 'male' then return null; end if;
  if ug = 'female' and coalesce(r.seats_offered, 4) <= 1 then
    return 'Male Passengers Only (1 Seat)';
  end if;
  if ug = 'male' and exists (
       select 1 from bookings
       where ride_id = p_ride and passenger_id <> p_user
         and ((status::text = 'pending' and safe_ride_hold) or (status::text = 'accepted' and gender_wait))) then
    select count(*) into v_taken from bookings
    where ride_id = p_ride and status::text = 'accepted' and passenger_id <> p_user;
    if coalesce(r.seats_offered, 4) - v_taken <= 1 then
      return 'Last Seat Reserved For A Female Passenger';
    end if;
  end if;
  return null;
end $$;
revoke all on function public.nx_safe_label(uuid, uuid) from public, anon, authenticated;

create or replace function public.nx_gender_block(p_ride uuid, p_passenger uuid)
returns text
language plpgsql stable security definer set search_path = public
as $$
declare
  v_driver uuid;
  v_women  boolean;
  dg text;
  pg text;
  v_label text;
begin
  select driver_id, coalesce(women_only, false) into v_driver, v_women from rides where id = p_ride;
  if v_driver is null then return null; end if;
  pg := nx_gender_of(p_passenger);
  dg := nx_gender_of(v_driver);
  if pg = '' then
    return 'Please complete your profile (Gender) first.';
  end if;
  if (v_women or dg = 'female') and pg <> 'female' then
    return 'This ride is for Female passengers only.';
  end if;
  v_label := nx_safe_label(p_ride, p_passenger);
  if v_label = 'Male Passengers Only (1 Seat)' then
    return 'Safe Ride Rule: This Ride Has Only 1 Seat. Only Male Passengers Can Join.';
  elsif v_label = 'Last Seat Reserved For A Female Passenger' then
    return 'The Last Seat Is Reserved For A Female Passenger (Safe Ride Rule).';
  end if;
  return null;
end $$;
revoke all on function public.nx_gender_block(uuid, uuid) from public, anon, authenticated;

-- Ride cards: label per ride for the signed-in Passenger.
create or replace function public.ride_safe_labels(p_rides uuid[])
returns table (ride_id uuid, label text)
language sql stable security definer set search_path = public
as $$
  select r.id, nx_safe_label(r.id, auth.uid())
  from rides r where r.id = any(p_rides)
$$;
revoke all on function public.ride_safe_labels(uuid[]) from public, anon;
grant execute on function public.ride_safe_labels(uuid[]) to authenticated;

-- 4. Driver can't accept a lone Female Passenger (rule 1) -------------------
create or replace function public._nx_bookings_gender_rule()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_msg    text;
  v_driver uuid;
begin
  if new.status::text not in ('pending', 'accepted') then
    return new;
  end if;
  if tg_op = 'UPDATE' and old.status::text = new.status::text then
    return new;
  end if;
  v_msg := nx_gender_block(new.ride_id, new.passenger_id);
  if v_msg is not null then
    raise exception using message = v_msg, hint = 'nexride_user';
  end if;

  if new.status::text = 'accepted' and not coalesce(new.alone_ok, false) then
    select driver_id into v_driver from rides where id = new.ride_id;
    if nx_gender_of(v_driver) = 'male' and nx_gender_of(new.passenger_id) = 'female'
       and nx_female_others(new.ride_id, new.passenger_id) = 0 then
      raise exception using
        message = 'Safe Ride Rule: Waiting For A 2nd Female Passenger. You Can Accept Her When Another Female Passenger Requests This Ride.',
        hint = 'nexride_user';
    end if;
  end if;
  return new;
end $$;

drop trigger if exists nx_bookings_gender_rule on public.bookings;
create trigger nx_bookings_gender_rule
  before insert or update of status on public.bookings
  for each row execute function public._nx_bookings_gender_rule();

-- 5. Pushes (rules 1, 2, 3) -------------------------------------------------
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
  v_her := coalesce((select nullif(btrim(full_name), '') from profiles where id = new.passenger_id),
                    'A Female Passenger');

  if tg_op = 'UPDATE' and new.status::text = 'pending'
     and new.safe_ride_hold is distinct from old.safe_ride_hold then
    begin
      if new.safe_ride_hold then
        -- Rule 1: Driver told why Accept is off.
        v_msg := 'Safe Ride Rule: ' || v_her || ' Requested Your Ride. You Can Accept Her When A 2nd Female Passenger Requests This Ride.';
        perform nx_notify(r.driver_id, 'Safe Ride Rule', v_msg, 'gender_wait', new.id);
        perform nx_push(array[r.driver_id], 'Safe Ride Rule', v_msg,
                        'gender_wait', 'booking', 'driver_ride', r.id::text, false, null);
      elsif not new.alone_ok then
        -- Rule 2: a 2nd Female Passenger asked → Driver can accept both.
        v_msg := 'A 2nd Female Passenger Requested Your Ride. You Can Now Accept ' || v_her || '.';
        perform nx_notify(r.driver_id, 'Safe Ride Rule', v_msg, 'gender_wait', new.id);
        perform nx_push(array[r.driver_id], 'Safe Ride Rule', v_msg,
                        'gender_wait', 'booking', 'driver_ride', r.id::text, false, null);
        v_msg := 'Another Female Passenger Requested This Ride. The Driver Can Now Accept You.';
        perform nx_notify(new.passenger_id, 'Safe Ride Rule', v_msg, 'gender_wait', new.id);
        perform nx_push(array[new.passenger_id], 'Safe Ride Rule', v_msg,
                        'gender_wait', 'booking', 'bookings', new.id::text, false, null);
      end if;
    exception when others then
      raise warning 'safe ride notify (hold): %', sqlerrm;
    end;
    return null;
  end if;

  -- Rule 3: a male Passenger was accepted while she is still on hold.
  if new.status::text = 'accepted'
     and (tg_op = 'INSERT' or old.status::text is distinct from 'accepted')
     and nx_gender_of(new.passenger_id) = 'male' then
    for w in
      select id, passenger_id from bookings
      where ride_id = r.id and status::text = 'pending' and safe_ride_hold
    loop
      v_her := coalesce((select nullif(btrim(full_name), '') from profiles where id = w.passenger_id),
                        'The Female Passenger');
      v_msg := 'A Male Passenger Has Joined. ' || v_her || ' Is Still Waiting For A 2nd Female Passenger.';
      begin
        perform nx_notify(w.passenger_id, 'Safe Ride Rule', v_msg, 'gender_wait', w.id);
        perform nx_push(array[w.passenger_id], 'Safe Ride Rule', v_msg,
                        'gender_wait', 'booking', 'bookings', w.id::text, false, null);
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
  raise warning '_nx_bookings_safe_ride_notify: %', sqlerrm;
  return null;
end $$;

drop trigger if exists nx_bookings_safe_ride_notify on public.bookings;
create trigger nx_bookings_safe_ride_notify
  after insert or update of status, safe_ride_hold on public.bookings
  for each row execute function public._nx_bookings_safe_ride_notify();

-- 6. Safety Alert helper ----------------------------------------------------
create or replace function public.nx_safety_alert(
  p_ride uuid, p_passenger uuid, p_cancelled_booking uuid, p_cancelled_passenger uuid,
  p_status text, p_why text
)
returns uuid
language plpgsql security definer set search_path = public
as $$
declare
  r    rides%rowtype;
  v_id uuid;
  v_when text;
begin
  select * into r from rides where id = p_ride;
  if not found then return null; end if;
  insert into safety_alerts (ride_id, driver_id, passenger_id, cancelled_booking_id,
                             cancelled_passenger_id, cancel_status, driver_gender,
                             passenger_gender, pickup, destination, departure_time)
  values (r.id, r.driver_id, p_passenger, p_cancelled_booking, p_cancelled_passenger, p_status,
          nx_gender_of(r.driver_id), nx_gender_of(p_passenger),
          r.pickup_location, r.destination, r.departure_time)
  on conflict (cancelled_booking_id) do nothing
  returning id into v_id;
  if v_id is null then return null; end if;

  begin
    v_when := to_char(r.departure_time at time zone 'Asia/Kuala_Lumpur', 'DD Mon, HH12:MI AM');
    insert into admin_notifications (type, title, body, link, urgent)
    values ('safety', 'Safety Alert: 1 Male + 1 Female in Car',
            coalesce((select full_name from profiles where id = r.driver_id), 'Driver') || ' (Driver) + '
            || coalesce((select full_name from profiles where id = p_passenger), 'Passenger')
            || ' · ' || coalesce(r.pickup_location, '?') || ' → ' || coalesce(r.destination, '?')
            || ' · ' || coalesce(v_when, '') || ' · ' || p_why,
            '/safety-alerts', true);
    perform log_activity('safety', 'Safety Alert: ' || p_why, 'ride', r.id::text,
      jsonb_build_object('alert_id', v_id, 'driver_id', r.driver_id, 'passenger_id', p_passenger,
                         'cancelled_passenger_id', p_cancelled_passenger, 'why', p_status), 'system');
  exception when others then
    raise warning 'safety alert notify: %', sqlerrm;
  end;
  return v_id;
end $$;
revoke all on function public.nx_safety_alert(uuid, uuid, uuid, uuid, text, text) from public, anon, authenticated;

-- 7. Rule 8: alert at the moment of the cancellation ------------------------
create or replace function public._nx_bookings_safety_alert()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_old   bookings%rowtype;
  r       rides%rowtype;
  v_left  record;
  v_n     int;
  v_st    text := 'removed';
  v_who   text;
  v_id    uuid;
  v_msg   text := 'Another Passenger Cancelled. You Can Continue This Trip. '
               || 'NexRide Admin Has Been Notified For Your Safety.';
begin
  v_old := old;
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
  where ride_id = r.id and status::text = 'accepted' and id <> v_old.id;
  if v_n <> 1 then return null; end if;

  select id, passenger_id into v_left from bookings
  where ride_id = r.id and status::text = 'accepted' and id <> v_old.id limit 1;
  if nx_gender_of(r.driver_id) = '' or nx_gender_of(v_left.passenger_id) = ''
     or nx_gender_of(r.driver_id) = nx_gender_of(v_left.passenger_id) then
    return null;
  end if;

  v_who := coalesce((select nullif(btrim(full_name), '') from profiles where id = v_old.passenger_id), 'A Passenger');
  v_id := nx_safety_alert(r.id, v_left.passenger_id, v_old.id, v_old.passenger_id, v_st, v_who || ' cancelled');
  if v_id is null then return null; end if;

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

drop trigger if exists nx_bookings_safety_alert on public.bookings;
create trigger nx_bookings_safety_alert
  after update of status or delete on public.bookings
  for each row execute function public._nx_bookings_safety_alert();

-- 8. Rules 4 + 5: still alone before pickup ---------------------------------
create or replace function public.nx_safe_ride_lone_check(p_ride uuid)
returns int
language plpgsql security definer set search_path = public
as $$
declare
  r     rides%rowtype;
  b     record;
  v_alt boolean;
  v_her text;
  v_n   int := 0;
begin
  select * into r from rides where id = p_ride;
  if not found or nx_gender_of(r.driver_id) <> 'male' then return 0; end if;
  perform nx_gender_sync(p_ride);

  for b in
    select id, passenger_id from bookings
    where ride_id = p_ride and status::text = 'pending' and safe_ride_hold
      and not alone_ok and alone_prompt_at is null
  loop
    v_her := coalesce((select nullif(btrim(full_name), '') from profiles where id = b.passenger_id),
                      'The Female Passenger');
    -- Another ride she could join: same route, ±1 hour, free seat, allowed,
    -- and safe for her (Female Driver, or another Female Passenger on it).
    v_alt := exists (
      select 1 from rides r2
      where r2.id <> p_ride and r2.driver_id <> b.passenger_id
        and r2.status::text = 'available'
        and coalesce(r2.trip_status, 'scheduled') = 'scheduled'
        and lower(btrim(r2.pickup_location)) = lower(btrim(r.pickup_location))
        and lower(btrim(r2.destination)) = lower(btrim(r.destination))
        and abs(extract(epoch from (r2.departure_time - r.departure_time))) <= 3600
        and coalesce(r2.available_seats, 0) > 0
        and nx_gender_block(r2.id, b.passenger_id) is null
        and (nx_gender_of(r2.driver_id) = 'female'
             or exists (select 1 from bookings x
                        where x.ride_id = r2.id and x.status::text in ('pending', 'accepted')
                          and nx_gender_of(x.passenger_id) = 'female')));

    begin
      if v_alt then
        perform set_config('nexride.free_cancel', '1', true);
        update bookings set status = 'cancelled', safe_ride_hold = false where id = b.id;
        perform set_config('nexride.free_cancel', '', true);
        perform nx_notify(b.passenger_id, 'Request Cancelled for Free',
          'No 2nd Female Passenger requested this ride, so your request was cancelled for free. Other rides are available. Tap to see them.',
          'gender_cancel', b.id);
        perform nx_push(array[b.passenger_id], 'Request Cancelled for Free',
          'No 2nd Female Passenger requested this ride. Other rides are available. Tap to see them.',
          'gender_cancel', 'booking', 'find_ride', p_ride::text, false, null);
        perform nx_notify(r.driver_id, 'Request Cancelled (Safe Ride Rule)',
          v_her || '''s request was cancelled for free: no 2nd Female Passenger requested this ride.',
          'gender_cancel', b.id);
        perform nx_push(array[r.driver_id], 'Request Cancelled (Safe Ride Rule)',
          v_her || '''s request was cancelled for free: no 2nd Female Passenger.',
          'gender_cancel', 'booking', 'driver_ride', p_ride::text, false, null);
        perform log_activity('safety', 'Safe Ride Rule: free cancel (no 2nd Female Passenger, other rides exist)',
          'booking', b.id::text, jsonb_build_object('ride_id', p_ride), 'system');
      else
        update bookings set alone_prompt_at = now() where id = b.id;
        perform nx_notify(b.passenger_id, 'Safe Ride Rule',
          'No 2nd Female Passenger And No Other Rides Available. Continue With This Ride Or Cancel?',
          'gender_prompt', b.id);
        perform nx_push(array[b.passenger_id], 'Safe Ride Rule',
          'No 2nd Female Passenger And No Other Rides Available. Continue With This Ride Or Cancel?',
          'gender_prompt', 'booking', 'bookings', b.id::text, true, null);
        perform nx_notify(r.driver_id, 'Safe Ride Rule',
          v_her || ' has no other ride. She is choosing to continue with your ride or cancel.',
          'gender_prompt', b.id);
        perform log_activity('safety', 'Safe Ride Rule: asked to continue alone or cancel (no other rides)',
          'booking', b.id::text, jsonb_build_object('ride_id', p_ride), 'system');
      end if;
    exception when others then
      raise warning 'lone check %: %', b.id, sqlerrm;
    end;
    v_n := v_n + 1;
  end loop;

  update rides set lone_check_at = now() where id = p_ride;
  return v_n;
end $$;
revoke all on function public.nx_safe_ride_lone_check(uuid) from public, anon, authenticated;

-- Strict mode: 30 min before pickup (runs in the existing cron tick).
-- (Replaces the old "cancel the waiting Female Passenger" tick.)
create or replace function public.nx_gender_tick()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  r   record;
  v_n int := 0;
begin
  if not strict_time_rules() then
    return jsonb_build_object('lone_checked', 0);
  end if;
  for r in
    select id from rides
    where status::text = 'available'
      and coalesce(trip_status, 'scheduled') = 'scheduled'
      and lone_check_at is null
      and departure_time <= now() + interval '30 minutes'
      and departure_time > now() - interval '1 hour'
      and nx_gender_of(driver_id) = 'male'
      and exists (select 1 from bookings b where b.ride_id = rides.id
                  and b.status::text = 'pending' and b.safe_ride_hold)
  loop
    v_n := v_n + nx_safe_ride_lone_check(r.id);
  end loop;
  return jsonb_build_object('lone_checked', v_n);
end $$;
revoke all on function public.nx_gender_tick() from public, anon, authenticated;

-- Demo mode: at I've Arrived. Backup Safety Alert at Start Trip.
create or replace function public._nx_rides_safe_ride_stage()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_left record;
  v_n    int;
begin
  if new.trip_status is not distinct from old.trip_status then return null; end if;

  if new.trip_status = 'arrived' and not strict_time_rules() then
    perform nx_safe_ride_lone_check(new.id);

  elsif new.trip_status = 'started' then
    select count(*) into v_n from bookings where ride_id = new.id and status::text = 'accepted';
    if v_n = 1 and not exists (select 1 from safety_alerts where ride_id = new.id) then
      select id, passenger_id into v_left from bookings
      where ride_id = new.id and status::text = 'accepted' limit 1;
      if nx_gender_of(new.driver_id) <> '' and nx_gender_of(v_left.passenger_id) <> ''
         and nx_gender_of(new.driver_id) <> nx_gender_of(v_left.passenger_id) then
        perform nx_safety_alert(new.id, v_left.passenger_id, null, null, 'start_backup',
                                'Trip started with 1 male + 1 female');
      end if;
    end if;
  end if;
  return null;
exception when others then
  raise warning '_nx_rides_safe_ride_stage: %', sqlerrm;   -- never blocks the trip
  return null;
end $$;

drop trigger if exists nx_rides_safe_ride_stage on public.rides;
create trigger nx_rides_safe_ride_stage
  after update of trip_status on public.rides
  for each row execute function public._nx_rides_safe_ride_stage();

-- 9. Her answer: Continue / Cancel (rule 5) ---------------------------------
create or replace function public.safe_ride_continue(p_booking uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  b     bookings%rowtype;
  r     rides%rowtype;
  v_her text;
begin
  select * into b from bookings where id = p_booking and passenger_id = auth.uid() for update;
  if not found or b.status::text <> 'pending' or b.alone_prompt_at is null then
    raise exception using message = 'This request can''t be changed any more.', hint = 'nexride_user';
  end if;
  select * into r from rides where id = b.ride_id;
  update bookings set alone_ok = true, gender_confirmed = true, safe_ride_hold = false where id = b.id;

  v_her := coalesce((select nullif(btrim(full_name), '') from profiles where id = b.passenger_id), 'The Female Passenger');
  perform nx_safety_alert(r.id, b.passenger_id, null, null, 'continued_alone',
                          v_her || ' chose to continue alone (no other rides)');
  begin
    perform nx_notify(r.driver_id, 'Safe Ride Rule',
      v_her || ' Chose To Continue With Your Ride. You Can Accept Her Now. NexRide Admin Has Been Notified For Safety.',
      'gender_prompt', b.id);
    perform nx_push(array[r.driver_id], 'Safe Ride Rule',
      v_her || ' Chose To Continue With Your Ride. You Can Accept Her Now.',
      'gender_prompt', 'booking', 'driver_ride', r.id::text, false, null);
    perform log_activity('safety', 'Safe Ride Rule: Passenger chose to continue alone',
      'booking', b.id::text, jsonb_build_object('ride_id', r.id), 'passenger');
  exception when others then null;
  end;
  return jsonb_build_object('status', 'continued');
end $$;
revoke all on function public.safe_ride_continue(uuid) from public, anon;
grant execute on function public.safe_ride_continue(uuid) to authenticated;

create or replace function public.safe_ride_cancel(p_booking uuid)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  b     bookings%rowtype;
  v_dr  uuid;
  v_her text;
begin
  select * into b from bookings where id = p_booking and passenger_id = auth.uid() for update;
  if not found or b.status::text <> 'pending' then
    raise exception using message = 'This request can''t be changed any more.', hint = 'nexride_user';
  end if;
  perform set_config('nexride.free_cancel', '1', true);
  update bookings set status = 'cancelled', safe_ride_hold = false where id = b.id;
  perform set_config('nexride.free_cancel', '', true);
  v_dr := (select driver_id from rides where id = b.ride_id);
  v_her := coalesce((select nullif(btrim(full_name), '') from profiles where id = b.passenger_id), 'The Female Passenger');
  begin
    perform nx_notify(v_dr, 'Request Cancelled (Safe Ride Rule)',
      v_her || ' cancelled her request for free (no 2nd Female Passenger).', 'gender_cancel', b.id);
    perform log_activity('safety', 'Safe Ride Rule: Passenger cancelled for free (alone)',
      'booking', b.id::text, jsonb_build_object('ride_id', b.ride_id), 'passenger');
  exception when others then null;
  end;
  return jsonb_build_object('status', 'cancelled');
end $$;
revoke all on function public.safe_ride_cancel(uuid) from public, anon;
grant execute on function public.safe_ride_cancel(uuid) to authenticated;

-- 10. Ride Details info for the app -----------------------------------------
create or replace function public.ride_gender_info(p_ride uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  r rides%rowtype;
  v_f int;
  v_mine boolean;
begin
  select * into r from rides where id = p_ride;
  if not found then return null; end if;
  select count(*) into v_f from bookings b
  where b.ride_id = p_ride and b.status::text = 'accepted' and nx_gender_of(b.passenger_id) = 'female';
  v_mine := exists (select 1 from bookings where ride_id = p_ride and passenger_id = auth.uid()
                    and status::text in ('pending', 'accepted'));
  return jsonb_build_object(
    'driver_gender', nx_gender_of(r.driver_id),
    'my_gender', nx_gender_of(auth.uid()),
    'female_passengers', v_f,
    'female_others', nx_female_others(p_ride, auth.uid()),
    'seats_offered', r.seats_offered,
    'safe_label', nx_safe_label(p_ride, auth.uid()),
    'blocked_msg', case when v_mine then null else nx_gender_block(p_ride, auth.uid()) end,
    'my_hold', exists (select 1 from bookings where ride_id = p_ride and passenger_id = auth.uid()
                       and status::text = 'pending' and safe_ride_hold),
    'booking_closes_at', r.departure_time - interval '10 minutes',
    'my_wait', false
  );
end $$;
revoke all on function public.ride_gender_info(uuid) from public, anon;
grant execute on function public.ride_gender_info(uuid) to authenticated;

-- 11. Re-check every open ride once -----------------------------------------
do $$
declare x record;
begin
  for x in select id from rides
           where coalesce(trip_status, 'scheduled') in ('scheduled', 'on_the_way', 'arrived')
             and status::text not in ('cancelled', 'completed', 'expired')
  loop
    perform nx_gender_sync(x.id);
  end loop;
end $$;

notify pgrst, 'reload schema';
