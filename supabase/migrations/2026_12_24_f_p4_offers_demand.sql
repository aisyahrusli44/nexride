-- ===========================================================================
-- NexRide, item 52 · Part 4: PICK UP REQUESTS + RIDE OFFER + DEMAND ALERTS
-- (replaces the High-only alert of item 46)
--
--   Demand alerts: every new open ride request counts the open requests on
--   its route (same pickup AREA → same destination, same 2-hour window,
--   same day). At 1 / 3 / 6 requests ONE push per level goes to every
--   verified Driver (not the passengers asking, not drivers already
--   offering that route/window, never admins):
--     1 "Passenger Needs a Ride" · 3 "Passengers Need a Ride"
--     6 "High Demand Near You"       Tap → Pick Up Requests
--   Dedupe: demand_alerts (one row per route + window + level).
--
--   Pick Up Requests (driver): pickup_request_groups(), pickup_requests()
--   send_ride_offer(): creates the ride (pickups ordered by time, leaves at
--     the earliest pickup) + one ride_offers row per passenger (10 minutes)
--   respond_ride_offer(): Confirm / Decline in one transaction
--     · one ride per passenger within ±1 hour
--     · confirm closes the request and cancels their other waiting offers
--   driver_offer_list(ride), my_ride_offer(offer), my_waiting_offers()
--
--   New table: ride_offers. New status value: ride_requests 'matched'.
--   demand_alerts gets a 'level' column (key now includes the level).
--
-- Needs Parts 1–3. Run once in the SQL Editor. Safe to run again.
-- ===========================================================================

select public.nx_allow_value('ride_requests', 'status', 'matched');

alter table public.ride_requests add column if not exists matched_ride_id uuid;


-- ===========================================================================
-- 1. ride_offers
-- ===========================================================================
create table if not exists public.ride_offers (
  id           uuid primary key default gen_random_uuid(),
  ride_id      uuid not null references public.rides (id) on delete cascade,
  request_id   uuid references public.ride_requests (id) on delete set null,
  passenger_id uuid not null references auth.users (id) on delete cascade,
  driver_id    uuid not null references auth.users (id) on delete cascade,
  pickup_location_id text,
  pickup_name  text,
  pickup_at    timestamptz,
  fare_shown   numeric(10,2),
  status       text not null default 'waiting'
               check (status in ('waiting', 'confirmed', 'declined', 'expired', 'cancelled')),
  booking_id   uuid,
  expires_at   timestamptz not null default now() + interval '10 minutes',
  responded_at timestamptz,
  created_at   timestamptz not null default now()
);

create index if not exists ride_offers_ride_idx      on public.ride_offers (ride_id);
create index if not exists ride_offers_passenger_idx on public.ride_offers (passenger_id, status);

alter table public.ride_offers enable row level security;

drop policy if exists ride_offers_select on public.ride_offers;
create policy ride_offers_select on public.ride_offers
  for select to authenticated
  using (passenger_id = auth.uid() or driver_id = auth.uid() or public.nx_is_admin_user());

revoke insert, update, delete on public.ride_offers from anon, authenticated;
grant select on public.ride_offers to authenticated;

do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'ride_offers') then
    execute 'alter publication supabase_realtime add table public.ride_offers';
  end if;
exception when others then
  raise notice 'realtime for ride_offers: %', sqlerrm;
end $$;


-- ===========================================================================
-- 2. Helpers
-- ===========================================================================
-- Area of a place: KSAS / KSAJS / OTHER (Town).
create or replace function public.nx_place_area(p_place text)
returns text
language sql stable security definer set search_path = public
as $$
  select coalesce(nullif(upper(btrim(campus::text)), ''), 'OTHER')
  from campus_locations where id::text = p_place;
$$;

create or replace function public.nx_place_name(p_place text)
returns text
language sql stable security definer set search_path = public
as $$ select location_name from campus_locations where id::text = p_place; $$;

-- First hour of the 2-hour window (same as the Smart Demand screen).
create or replace function public.nx_slot(p_time time)
returns integer
language sql immutable
as $$
  select case when extract(hour from p_time)::int % 2 = 1
              then extract(hour from p_time)::int
              else greatest(extract(hour from p_time)::int - 1, 1) end;
$$;

-- A request's time as timestamptz (Malaysia time).
create or replace function public.nx_request_at(p_date date, p_time time)
returns timestamptz
language sql immutable
as $$ select (p_date + p_time) at time zone 'Asia/Kuala_Lumpur'; $$;

create or replace function public.nx_area_label(p_area text)
returns text
language sql immutable
as $$ select case upper(coalesce(p_area, '')) when 'KSAS' then 'KSAS' when 'KSAJS' then 'KSAJS' else 'Town' end; $$;

grant execute on function public.nx_place_area(text) to authenticated;
grant execute on function public.nx_place_name(text) to authenticated;
grant execute on function public.nx_slot(time) to authenticated;
grant execute on function public.nx_request_at(date, time) to authenticated;
grant execute on function public.nx_area_label(text) to authenticated;


-- ===========================================================================
-- 3. demand_alerts: one row per route + window + level
-- ===========================================================================
create table if not exists public.demand_alerts (
  travel_date              date        not null,
  pickup_location_id       text        not null,
  destination_location_id  text        not null default '',
  slot                     integer     not null,
  requests                 integer     not null,
  drivers_told             integer     not null default 0,
  sent_at                  timestamptz not null default now()
);
alter table public.demand_alerts add column if not exists level integer not null default 6;

do $$
declare v_pk text;
begin
  select conname into v_pk from pg_constraint
  where conrelid = 'public.demand_alerts'::regclass and contype = 'p';
  if v_pk is not null and pg_get_constraintdef((select oid from pg_constraint where conname = v_pk
       and conrelid = 'public.demand_alerts'::regclass)) not ilike '%level%' then
    execute format('alter table public.demand_alerts drop constraint %I', v_pk);
    v_pk := null;
  end if;
  if v_pk is null then
    alter table public.demand_alerts
      add primary key (travel_date, pickup_location_id, destination_location_id, slot, level);
  end if;
end $$;

alter table public.demand_alerts enable row level security;
revoke all on public.demand_alerts from anon, authenticated;


-- ===========================================================================
-- 4. The demand trigger (same trigger name as before)
--    pickup_location_id in demand_alerts now holds the pickup AREA.
-- ===========================================================================
create or replace function public._push_demand()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_area   text;
  v_dest   text := coalesce(new.destination_location_id::text, '');
  v_slot   int;
  v_count  int;
  v_level  int;
  v_title  text;
  v_body   text;
  v_to     text;
  v_when   text;
  v_users  uuid[];
  v_start  timestamptz;
  v_end    timestamptz;
begin
  if new.status::text <> 'open' or new.departure_time is null
     or new.pickup_location_id is null or new.travel_date is null then
    return new;
  end if;
  if nx_request_at(new.travel_date, new.departure_time) < now() then
    return new;
  end if;

  v_area := coalesce(nx_place_area(new.pickup_location_id::text), 'OTHER');
  v_slot := nx_slot(new.departure_time);

  select count(*) into v_count
  from ride_requests q
  where q.status::text = 'open'
    and q.travel_date = new.travel_date
    and coalesce(nx_place_area(q.pickup_location_id::text), 'OTHER') = v_area
    and coalesce(q.destination_location_id::text, '') = v_dest
    and nx_slot(q.departure_time) = v_slot;

  v_level := case when v_count >= 6 then 6 when v_count >= 3 then 3 when v_count >= 1 then 1 end;
  if v_level is null then
    return new;
  end if;

  -- Once per level: only the first insert gets through. Lower levels that
  -- were skipped (two requests at once) are marked as sent too.
  insert into demand_alerts (travel_date, pickup_location_id, destination_location_id, slot, requests, level)
  values (new.travel_date, v_area, v_dest, v_slot, v_count, v_level)
  on conflict do nothing;
  if not found then
    return new;
  end if;
  insert into demand_alerts (travel_date, pickup_location_id, destination_location_id, slot, requests, level)
  select new.travel_date, v_area, v_dest, v_slot, v_count, l
  from unnest(array[1, 3]) l where l < v_level
  on conflict do nothing;

  v_to   := coalesce(nx_place_name(v_dest), 'your destination');
  v_when := ltrim(to_char(make_time(v_slot, 0, 0), 'HH12:MI AM'), '0');
  v_title := case v_level when 1 then 'Passenger Needs a Ride'
                          when 3 then 'Passengers Need a Ride'
                          else 'High Demand Near You' end;
  v_body := v_count || case when v_count = 1 then ' Passenger needs' else ' Passengers need' end
            || ' a ride from ' || nx_area_label(v_area) || ' to ' || v_to
            || ' around ' || v_when || '. Tap to pick them up.';

  v_start := nx_request_at(new.travel_date, make_time(v_slot, 0, 0));
  v_end   := v_start + interval '2 hours';

  select array_agg(p.id) into v_users
  from profiles p
  where coalesce(p.is_verified_driver, false)
    and coalesce(p.role::text, '') <> 'admin'
    and not exists (
      select 1 from ride_requests q
      where q.passenger_id = p.id and q.status::text = 'open'
        and q.travel_date = new.travel_date
        and coalesce(q.destination_location_id::text, '') = v_dest
        and nx_slot(q.departure_time) = v_slot)
    and not exists (
      select 1 from rides r
      where r.driver_id = p.id
        and coalesce(nx_place_area(r.pickup_location_id::text), 'OTHER') = v_area
        and coalesce(r.destination_location_id::text, '') = v_dest
        and r.departure_time >= v_start and r.departure_time < v_end
        and coalesce(r.status::text, '') not in ('cancelled', 'expired', 'completed'));

  if v_users is null then
    return new;
  end if;

  update demand_alerts set drivers_told = cardinality(v_users)
  where travel_date = new.travel_date and pickup_location_id = v_area
    and destination_location_id = v_dest and slot = v_slot and level = v_level;

  perform nx_notify(u, v_title, v_body, 'demand', null) from unnest(v_users) u;
  perform nx_push(
    v_users, v_title, v_body,
    'demand', 'reminders', 'pickup_requests',
    v_area || '|' || v_dest || '|' || new.travel_date::text || '|' || v_slot,
    false, 'android');
  return new;
exception when others then
  raise warning '_push_demand: %', sqlerrm;   -- never block the request
  return new;
end $$;

drop trigger if exists push_demand on public.ride_requests;
create trigger push_demand
  after insert on public.ride_requests
  for each row execute function public._push_demand();


-- ===========================================================================
-- 5. Pick Up Requests (driver)
-- ===========================================================================
create or replace function public.nx_require_driver()
returns void
language plpgsql stable security definer set search_path = public
as $$
begin
  if not exists (select 1 from profiles where id = auth.uid() and coalesce(is_verified_driver, false)) then
    raise exception using message = 'Only verified Drivers can pick up passengers.', hint = 'nexride_user';
  end if;
end $$;

-- "Going Your Way" groups: area → destination → day + 2-hour window.
create or replace function public.pickup_request_groups()
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  perform nx_require_driver();
  return coalesce((
    select jsonb_agg(g order by g.at)
    from (
      select coalesce(nx_place_area(q.pickup_location_id::text), 'OTHER') as area,
             q.destination_location_id::text as destination_id,
             nx_place_name(q.destination_location_id::text) as destination,
             q.travel_date as date,
             nx_slot(q.departure_time) as slot,
             min(nx_request_at(q.travel_date, q.departure_time)) as at,
             count(*) as requests,
             coalesce(sum(coalesce(q.passenger_count, 1)), 0) as passengers
      from ride_requests q
      where q.status::text = 'open'
        and q.passenger_id <> auth.uid()
        and nx_request_at(q.travel_date, q.departure_time) > now()
      group by 1, 2, 3, 4, 5
    ) g), '[]'::jsonb);
end $$;

-- Requests in one area → destination, ±30 min of p_time (or the 2-hour
-- window p_slot when no time is given).
create or replace function public.pickup_requests(
  p_area text, p_destination text, p_date date, p_slot integer default null, p_time time default null
)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  perform nx_require_driver();
  return coalesce((
    select jsonb_agg(x order by x.at)
    from (
      select q.id, q.passenger_id,
             coalesce(p.full_name, 'Passenger') as name, p.avatar_url, p.gender,
             q.pickup_location_id::text as pickup_id,
             nx_place_name(q.pickup_location_id::text) as pickup,
             q.destination_location_id::text as destination_id,
             nx_place_name(q.destination_location_id::text) as destination,
             nx_request_at(q.travel_date, q.departure_time) as at,
             coalesce(q.passenger_count, 1) as seats,
             q.note,
             (select o.status from ride_offers o
              where o.request_id = q.id and o.driver_id = auth.uid()
              order by o.created_at desc limit 1) as my_offer
      from ride_requests q
      left join profiles p on p.id = q.passenger_id
      where q.status::text = 'open'
        and q.passenger_id <> auth.uid()
        and coalesce(nx_place_area(q.pickup_location_id::text), 'OTHER') = upper(p_area)
        and q.destination_location_id::text = p_destination
        and q.travel_date = p_date
        and nx_request_at(q.travel_date, q.departure_time) > now()
        and (
          (p_time is not null and abs(extract(epoch from (q.departure_time - p_time))) <= 1800)
          or (p_time is null and p_slot is not null and nx_slot(q.departure_time) = p_slot)
          or (p_time is null and p_slot is null)
        )
    ) x), '[]'::jsonb);
end $$;

revoke all on function public.pickup_request_groups() from public, anon;
revoke all on function public.pickup_requests(text, text, date, integer, time) from public, anon;
grant execute on function public.pickup_request_groups() to authenticated;
grant execute on function public.pickup_requests(text, text, date, integer, time) to authenticated;


-- ===========================================================================
-- 6. send_ride_offer
--    New ride: p_ride null → created from the requests (pickups ordered by
--    time, leaves at the earliest pickup, destination of the requests).
--    Freed seat: p_ride = your existing ride → offers added to it.
-- ===========================================================================
create or replace function public.send_ride_offer(
  p_request_ids uuid[],
  p_vehicle     uuid,
  p_distance_km numeric,
  p_ride        uuid default null
)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_me     uuid := auth.uid();
  v_cap    integer;
  v_seats  integer;
  v_wait   integer;
  v_first  record;
  v_ride   rides%rowtype;
  v_name   text;
  q        record;
  v_offer  uuid;
  v_count  integer := 0;
begin
  perform nx_require_driver();
  if coalesce(cardinality(p_request_ids), 0) = 0 then
    raise exception using message = 'Choose at least one Passenger.', hint = 'nexride_user';
  end if;

  select coalesce(seat_capacity, 4) into v_cap from vehicles where id = p_vehicle and owner_id = v_me;
  if v_cap is null then
    select coalesce(seat_capacity, 4) into v_cap from vehicles where id = p_vehicle;
  end if;
  if v_cap is null then
    raise exception using message = 'Add your vehicle first.', hint = 'nexride_user';
  end if;

  -- Requests still open, one destination.
  if exists (select 1 from ride_requests where id = any(p_request_ids) and status::text <> 'open') then
    raise exception using
      message = 'A Passenger you chose already found a ride. Pull down to refresh.', hint = 'nexride_user';
  end if;
  if (select count(distinct destination_location_id) from ride_requests where id = any(p_request_ids)) > 1 then
    raise exception using message = 'Choose Passengers going to the same destination.', hint = 'nexride_user';
  end if;
  select coalesce(sum(coalesce(passenger_count, 1)), 0) into v_seats
  from ride_requests where id = any(p_request_ids);

  if p_ride is null then
    if v_seats > v_cap then
      raise exception using
        message = 'You can choose up to ' || v_cap || ' Passengers for this car.', hint = 'nexride_user';
    end if;

    select q2.pickup_location_id::text as pickup_id, q2.destination_location_id::text as dest_id,
           nx_request_at(q2.travel_date, q2.departure_time) as at
    into v_first
    from ride_requests q2 where q2.id = any(p_request_ids)
    order by nx_request_at(q2.travel_date, q2.departure_time) limit 1;

    insert into rides (driver_id, vehicle_id, pickup_location, destination,
                       pickup_location_id, destination_location_id, departure_time,
                       available_seats, fare, distance_km, status, notes)
    values (v_me, p_vehicle,
            coalesce(nx_place_name(v_first.pickup_id), 'Pickup'),
            coalesce(nx_place_name(v_first.dest_id), 'Destination'),
            v_first.pickup_id, v_first.dest_id, v_first.at,
            v_cap, 1, p_distance_km, 'available',
            'Created from Pick Up Requests.')
    returning * into v_ride;
  else
    select * into v_ride from rides where id = p_ride and driver_id = v_me for update;
    if not found then
      raise exception using message = 'This ride could not be found.', hint = 'nexride_user';
    end if;
    select count(*) into v_wait from ride_offers where ride_id = p_ride and status = 'waiting' and expires_at > now();
    if v_seats > coalesce(v_ride.available_seats, 0) - v_wait then
      raise exception using
        message = 'Only ' || greatest(coalesce(v_ride.available_seats, 0) - v_wait, 0)
                  || ' seat(s) free on this ride.', hint = 'nexride_user';
    end if;
  end if;

  v_name := coalesce(nx_first_name(v_me), 'A driver');

  for q in
    select q3.*, nx_request_at(q3.travel_date, q3.departure_time) as at
    from ride_requests q3 where q3.id = any(p_request_ids)
    order by nx_request_at(q3.travel_date, q3.departure_time)
  loop
    -- Expire this driver's older waiting offer to the same request.
    update ride_offers set status = 'cancelled'
    where request_id = q.id and driver_id = v_me and status = 'waiting';

    insert into ride_offers (ride_id, request_id, passenger_id, driver_id,
                             pickup_location_id, pickup_name, pickup_at, fare_shown)
    values (v_ride.id, q.id, q.passenger_id, v_me, q.pickup_location_id::text,
            nx_place_name(q.pickup_location_id::text), q.at,
            (select fare from rides where id = v_ride.id))
    returning id into v_offer;
    v_count := v_count + 1;

    begin
      perform nx_notify(q.passenger_id, 'Ride Offer from ' || v_name,
        v_name || ' can pick you up at ' || coalesce(nx_place_name(q.pickup_location_id::text), 'your pickup')
        || ', ' || ltrim(to_char(q.at at time zone 'Asia/Kuala_Lumpur', 'HH12:MI AM'), '0')
        || '. Confirm within 10 minutes.', 'ride_offer', null);
      perform nx_push(array[q.passenger_id], 'Ride Offer from ' || v_name,
        'Pickup at ' || coalesce(nx_place_name(q.pickup_location_id::text), 'your pickup')
        || ', ' || ltrim(to_char(q.at at time zone 'Asia/Kuala_Lumpur', 'HH12:MI AM'), '0')
        || '. Confirm within 10 minutes.',
        'ride_offer', 'booking', 'ride_offer', v_offer::text, true, 'android');
    exception when others then
      raise warning 'ride offer push failed: %', sqlerrm;
    end;
  end loop;

  perform log_activity('trip', 'Sent ride offer to ' || v_count || ' Passenger'
                       || case when v_count = 1 then '' else 's' end || ' · '
                       || coalesce(nx_ride_route(v_ride.id), 'ride'),
                       'ride', v_ride.id::text, jsonb_build_object('offers', v_count), 'driver');

  return jsonb_build_object('ride_id', v_ride.id, 'offers', v_count);
end $$;

revoke all on function public.send_ride_offer(uuid[], uuid, numeric, uuid) from public, anon;
grant execute on function public.send_ride_offer(uuid[], uuid, numeric, uuid) to authenticated;


-- ===========================================================================
-- 7. respond_ride_offer (passenger): Confirm or Decline, one transaction
-- ===========================================================================
create or replace function public.respond_ride_offer(p_offer uuid, p_accept boolean)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  o        ride_offers%rowtype;
  r        rides%rowtype;
  v_unpaid text;
  v_clash  timestamptz;
  v_book   uuid;
  v_name   text;
begin
  select * into o from ride_offers where id = p_offer for update;
  if not found or o.passenger_id is distinct from auth.uid() then
    raise exception using message = 'This offer could not be found.', hint = 'nexride_user';
  end if;
  if o.status <> 'waiting' then
    raise exception using
      message = case o.status
        when 'confirmed' then 'You already confirmed this ride.'
        when 'expired'   then 'This offer has expired. Your request is still open for other Drivers.'
        else 'This offer is no longer available.' end,
      hint = 'nexride_user';
  end if;
  if o.expires_at <= now() then
    update ride_offers set status = 'expired' where id = p_offer;
    -- Keep the expired state: return instead of raising (a raise would undo it).
    return jsonb_build_object('status', 'expired',
      'message', 'This offer has expired. Your request is still open for other Drivers.');
  end if;

  v_name := coalesce(nx_first_name(auth.uid()), 'A passenger');

  if not p_accept then
    update ride_offers set status = 'declined', responded_at = now() where id = p_offer;
    begin
      perform nx_notify(o.driver_id, v_name || ' declined your offer',
        'The seat is free again. You can offer it to another Passenger.', 'ride_offer', null);
    exception when others then null;
    end;
    return jsonb_build_object('status', 'declined');
  end if;

  -- Unpaid fare?
  v_unpaid := nx_unpaid_driver_name(auth.uid());
  if v_unpaid is not null then
    raise exception using message = 'You have an unpaid fare. Pay ' || v_unpaid || ' first.', hint = 'nexride_user';
  end if;

  select * into r from rides where id = o.ride_id for update;
  if not found or coalesce(r.status::text, '') in ('cancelled', 'expired', 'completed')
     or coalesce(r.trip_status, 'scheduled') <> 'scheduled' then
    update ride_offers set status = 'cancelled' where id = p_offer;
    return jsonb_build_object('status', 'gone', 'message', 'Sorry, this ride is no longer available.');
  end if;
  if coalesce(r.available_seats, 0) <= 0 then
    update ride_offers set status = 'cancelled' where id = p_offer;
    return jsonb_build_object('status', 'gone', 'message', 'Sorry, this seat is gone. Your request is still open.');
  end if;

  -- One ride per passenger within ±1 hour.
  select r2.departure_time into v_clash
  from bookings b join rides r2 on r2.id = b.ride_id
  where b.passenger_id = auth.uid()
    and b.status::text in ('pending', 'accepted')
    and r2.id <> r.id
    and coalesce(r2.status::text, '') not in ('cancelled', 'expired', 'completed')
    and abs(extract(epoch from (r2.departure_time - r.departure_time))) < 3600
  limit 1;
  if v_clash is not null then
    raise exception using
      message = 'You already have a ride at '
                || ltrim(to_char(v_clash at time zone 'Asia/Kuala_Lumpur', 'HH12:MI AM'), '0')
                || '. Cancel it first to take this one.',
      hint = 'nexride_user';
  end if;

  insert into bookings (ride_id, passenger_id, status, fare_locked)
  values (r.id, auth.uid(), 'accepted', least(coalesce(o.fare_shown, r.fare), r.fare))
  returning id into v_book;

  update rides set available_seats = greatest(coalesce(available_seats, 0) - 1, 0) where id = r.id;

  update ride_offers set status = 'confirmed', responded_at = now(), booking_id = v_book where id = p_offer;
  update ride_offers set status = 'cancelled'
  where passenger_id = auth.uid() and status = 'waiting' and id <> p_offer;
  if o.request_id is not null then
    update ride_requests set status = 'matched', matched_ride_id = r.id where id = o.request_id;
  end if;

  begin
    perform nx_notify(o.driver_id, v_name || ' confirmed your ride',
      v_name || ' will meet you at ' || coalesce(o.pickup_name, 'the pickup') || '.', 'ride_offer', v_book);
    perform nx_push(array[o.driver_id], v_name || ' confirmed your ride',
      v_name || ' will meet you at ' || coalesce(o.pickup_name, 'the pickup') || '.',
      'offer_confirmed', 'booking', 'driver_ride', r.id::text, false, 'android');
  exception when others then
    raise warning 'offer confirm push failed: %', sqlerrm;
  end;
  perform log_activity('trip', 'Confirmed ride offer · ' || coalesce(nx_ride_route(r.id), 'ride'),
                       'booking', v_book::text, jsonb_build_object('offer_id', p_offer), 'passenger');

  return jsonb_build_object('status', 'confirmed', 'booking_id', v_book);
end $$;

revoke all on function public.respond_ride_offer(uuid, boolean) from public, anon;
grant execute on function public.respond_ride_offer(uuid, boolean) to authenticated;


-- ===========================================================================
-- 8. Lists for the screens
-- ===========================================================================
-- Driver: the Waiting list of one ride.
create or replace function public.driver_offer_list(p_ride uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  if not exists (select 1 from rides where id = p_ride and driver_id = auth.uid()) then
    raise exception using message = 'This ride could not be found.', hint = 'nexride_user';
  end if;
  return jsonb_build_object(
    'ride', (select jsonb_build_object('id', id, 'available_seats', available_seats, 'fare', fare,
                                       'trip_fare', trip_fare, 'distance_km', distance_km,
                                       'departure_time', departure_time, 'pickup', pickup_location,
                                       'destination', destination, 'vehicle_id', vehicle_id,
                                       'pickup_location_id', pickup_location_id,
                                       'destination_location_id', destination_location_id)
             from rides where id = p_ride),
    'offers', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', o.id, 'passenger_id', o.passenger_id,
        'name', coalesce(p.full_name, 'Passenger'), 'avatar_url', p.avatar_url,
        'pickup', o.pickup_name, 'pickup_at', o.pickup_at,
        'status', case when o.status = 'waiting' and o.expires_at <= now() then 'expired' else o.status end,
        'expires_at', o.expires_at, 'request_id', o.request_id
      ) order by o.pickup_at, o.created_at)
      from ride_offers o left join profiles p on p.id = o.passenger_id
      where o.ride_id = p_ride), '[]'::jsonb));
end $$;

-- Passenger: one offer with everything the Ride Offer screen shows.
create or replace function public.my_ride_offer(p_offer uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  o ride_offers%rowtype;
begin
  select * into o from ride_offers where id = p_offer and passenger_id = auth.uid();
  if not found then
    raise exception using message = 'This offer could not be found.', hint = 'nexride_user';
  end if;
  return (
    select jsonb_build_object(
      'id', o.id, 'status', case when o.status = 'waiting' and o.expires_at <= now() then 'expired' else o.status end,
      'expires_at', o.expires_at, 'booking_id', o.booking_id,
      'pickup', o.pickup_name, 'pickup_at', o.pickup_at, 'fare', least(coalesce(o.fare_shown, r.fare), r.fare),
      'ride_id', r.id, 'destination', r.destination, 'departure_time', r.departure_time,
      'distance_km', r.distance_km, 'trip_fare', r.trip_fare,
      'available_seats', r.available_seats, 'passengers', nx_ride_pax(r.id),
      'driver_id', r.driver_id, 'driver_name', coalesce(d.full_name, 'Driver'), 'driver_avatar', d.avatar_url,
      'car', (select jsonb_build_object('model', v.vehicle_model, 'colour', v.color,
                                        'plate', v.registration_number)
              from vehicles v where v.id = r.vehicle_id),
      'stops', coalesce((
        select jsonb_agg(jsonb_build_object('pickup', o2.pickup_name, 'at', o2.pickup_at,
                                            'me', o2.passenger_id = auth.uid())
                         order by o2.pickup_at)
        from ride_offers o2 where o2.ride_id = r.id and o2.status in ('waiting', 'confirmed')), '[]'::jsonb)
    )
    from rides r left join profiles d on d.id = r.driver_id
    where r.id = o.ride_id);
end $$;

-- Passenger: offers still waiting for me (My requests screen).
create or replace function public.my_waiting_offers()
returns jsonb
language sql stable security definer set search_path = public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', o.id, 'driver_name', coalesce(p.full_name, 'Driver'), 'pickup', o.pickup_name,
    'pickup_at', o.pickup_at, 'expires_at', o.expires_at, 'request_id', o.request_id
  ) order by o.expires_at), '[]'::jsonb)
  from ride_offers o left join profiles p on p.id = o.driver_id
  where o.passenger_id = auth.uid() and o.status = 'waiting' and o.expires_at > now();
$$;

revoke all on function public.driver_offer_list(uuid) from public, anon;
revoke all on function public.my_ride_offer(uuid) from public, anon;
revoke all on function public.my_waiting_offers() from public, anon;
grant execute on function public.driver_offer_list(uuid) to authenticated;
grant execute on function public.my_ride_offer(uuid) to authenticated;
grant execute on function public.my_waiting_offers() to authenticated;


-- ===========================================================================
-- 9. Expire waiting offers (called by the cron tick)
-- ===========================================================================
create or replace function public.nx_offer_tick()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare v_n int;
begin
  update ride_offers set status = 'expired'
  where status = 'waiting' and expires_at <= now();
  get diagnostics v_n = row_count;
  return jsonb_build_object('offers_expired', v_n);
end $$;

revoke all on function public.nx_offer_tick() from public, anon, authenticated;

grant execute on function public.respond_ride_offer(uuid, boolean) to authenticated;
grant execute on function public.send_ride_offer(uuid[], uuid, numeric, uuid) to authenticated;
notify pgrst, 'reload schema';
