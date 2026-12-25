-- ===========================================================================
-- Item 54b · Pick Up Requests: "Also On Your Way". Run after Item 54 (A–D).
-- Safe to run again.
--
--   pickup_requests_on_route(): open requests with a DIFFERENT destination
--     whose pickup AND drop-off are both within 500 m of the main route
--     (Google Maps route sent by the app), pickup before drop-off, pickup
--     time inside the group's ±30 min window, not offered by another Driver,
--     Gender Safety Rules + no ride clash within ±1 hour.
--   send_ride_offer(): + p_extra_ids / p_points. Stops are ordered along the
--     route, one ride is created, one offer per Passenger (10 minutes).
--     Fares: Item 54 formula with n = all Passengers chosen; extra
--     Passengers pay by their own KM.
--   respond_ride_offer(): copies the extra Passenger's own KM to the booking
--     so later fare recalculations keep their own fare.
--
--   New columns: ride_offers.dropoff_location_id, dropoff_name, own_km,
--                along_route
-- ===========================================================================

alter table public.ride_offers add column if not exists dropoff_location_id text;
alter table public.ride_offers add column if not exists dropoff_name text;
alter table public.ride_offers add column if not exists own_km numeric(8,2);
alter table public.ride_offers add column if not exists along_route boolean not null default false;


-- ===========================================================================
-- 1. Requests "Also On Your Way"
-- ===========================================================================
create or replace function public.pickup_requests_on_route(
  p_destination text,
  p_points      jsonb,
  p_from        timestamptz,
  p_to          timestamptz
)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  v_me      uuid := auth.uid();
  v_female  boolean := nx_gender_of(auth.uid()) = 'female';
  q         record;
  ha        record;
  hb        record;
  v_out     jsonb := '[]'::jsonb;
  v_km      numeric;
  v_extra   integer;
begin
  perform nx_require_driver();
  if p_points is null or jsonb_array_length(p_points) < 2 then
    return v_out;
  end if;

  for q in
    select rq.id, rq.passenger_id, rq.passenger_count,
           rq.pickup_location_id::text  as pickup_id,
           rq.destination_location_id::text as dropoff_id,
           nx_request_at(rq.travel_date, rq.departure_time) as at,
           pk.latitude::double precision as plat, pk.longitude::double precision as plng,
           dp.latitude::double precision as dlat, dp.longitude::double precision as dlng,
           coalesce(pr.full_name, 'Passenger') as name, pr.avatar_url, pr.gender::text as gender
    from ride_requests rq
    join campus_locations pk on pk.id::text = rq.pickup_location_id::text
    join campus_locations dp on dp.id::text = rq.destination_location_id::text
    left join profiles pr on pr.id = rq.passenger_id
    where rq.status::text = 'open'
      and rq.passenger_id <> v_me
      and rq.destination_location_id::text <> coalesce(p_destination, '')
      and nx_request_at(rq.travel_date, rq.departure_time) between p_from and p_to
      and nx_request_at(rq.travel_date, rq.departure_time) > now()
      and pk.latitude is not null and dp.latitude is not null
      -- Not already offered by another Driver.
      and not exists (select 1 from ride_offers o
                      where o.request_id = rq.id and o.status = 'waiting'
                        and o.expires_at > now() and o.driver_id <> v_me)
      -- Gender Safety Rule: a Female Driver takes Female Passengers only.
      -- (A Male Driver's single Female Passenger waits for a 2nd one when
      --  she confirms, same as every booking.)
      and (not v_female or nx_gender_of(rq.passenger_id) = 'female')
      -- One ride per Passenger within ±1 hour.
      and not exists (
        select 1 from bookings b join rides r2 on r2.id = b.ride_id
        where b.passenger_id = rq.passenger_id
          and b.status::text in ('pending', 'accepted')
          and coalesce(r2.status::text, '') not in ('cancelled', 'expired', 'completed')
          and abs(extract(epoch from (r2.departure_time
                                      - nx_request_at(rq.travel_date, rq.departure_time)))) < 3600)
  loop
    select * into ha from nx_route_hit(p_points, q.plat, q.plng);
    select * into hb from nx_route_hit(p_points, q.dlat, q.dlng);
    if ha.off_m is null or hb.off_m is null or ha.off_m > 500 or hb.off_m > 500
       or hb.along_m <= ha.along_m then
      continue;
    end if;
    v_km := greatest(round((hb.along_m - ha.along_m) / 1000), 1);
    -- Extra minutes for the Driver: drive to each stop and back to the
    -- route (30 km/h on campus roads) + 1 minute per stop.
    v_extra := ceil((2 * (ha.off_m + hb.off_m)) / 8.33 / 60 + 2)::integer;
    v_out := v_out || jsonb_build_array(jsonb_build_object(
      'id', q.id, 'passenger_id', q.passenger_id, 'name', q.name, 'avatar_url', q.avatar_url,
      'gender', q.gender, 'seats', coalesce(q.passenger_count, 1),
      'pickup_id', q.pickup_id, 'pickup', nx_place_name(q.pickup_id),
      'dropoff_id', q.dropoff_id, 'dropoff', nx_place_name(q.dropoff_id),
      'at', q.at, 'own_km', v_km, 'extra_min', v_extra,
      'pickup_along_m', round(ha.along_m), 'dropoff_along_m', round(hb.along_m),
      'my_offer', (select o.status from ride_offers o
                   where o.request_id = q.id and o.driver_id = v_me
                   order by o.created_at desc limit 1)));
  end loop;

  return coalesce((select jsonb_agg(e order by (e->>'at')) from jsonb_array_elements(v_out) e), '[]'::jsonb);
end $$;

revoke all on function public.pickup_requests_on_route(text, jsonb, timestamptz, timestamptz) from public, anon;
grant execute on function public.pickup_requests_on_route(text, jsonb, timestamptz, timestamptz) to authenticated;


-- ===========================================================================
-- 2. send_ride_offer: main requests + "Also On Your Way" requests
-- ===========================================================================
drop function if exists public.send_ride_offer(uuid[], uuid, numeric, uuid);
create or replace function public.send_ride_offer(
  p_request_ids uuid[],
  p_vehicle     uuid,
  p_distance_km numeric,
  p_ride        uuid  default null,
  p_extra_ids   uuid[] default null,
  p_points      jsonb default null
)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_me     uuid := auth.uid();
  v_all    uuid[] := coalesce(p_request_ids, '{}') || coalesce(p_extra_ids, '{}');
  v_cap    integer;
  v_seats  integer;
  v_wait   integer;
  v_first  record;
  v_dest   text;
  v_ride   rides%rowtype;
  v_name   text;
  v_trip   numeric;
  v_n      integer;
  v_pts    jsonb;
  q        record;
  ha       record;
  hb       record;
  v_offer  uuid;
  v_count  integer := 0;
  v_extra  integer := 0;
  v_km     numeric;
  v_fare   numeric;
begin
  perform nx_require_driver();
  if coalesce(cardinality(v_all), 0) = 0 then
    raise exception using message = 'Choose at least one Passenger.', hint = 'nexride_user';
  end if;

  select coalesce(seat_capacity, 4) into v_cap from vehicles where id = p_vehicle and owner_id = v_me;
  if v_cap is null then
    select coalesce(seat_capacity, 4) into v_cap from vehicles where id = p_vehicle;
  end if;
  if v_cap is null then
    raise exception using message = 'Add your vehicle first.', hint = 'nexride_user';
  end if;

  if exists (select 1 from ride_requests where id = any(v_all) and status::text <> 'open') then
    raise exception using
      message = 'A Passenger you chose already found a ride. Pull down to refresh.', hint = 'nexride_user';
  end if;
  if (select count(distinct destination_location_id) from ride_requests
      where id = any(coalesce(p_request_ids, '{}'))) > 1 then
    raise exception using message = 'Choose Passengers going to the same destination.', hint = 'nexride_user';
  end if;
  select coalesce(sum(coalesce(passenger_count, 1)), 0) into v_seats
  from ride_requests where id = any(v_all);

  if p_ride is null then
    if v_seats > v_cap then
      raise exception using
        message = 'Your car has ' || v_cap || ' Seats. Untick a Passenger to choose another.',
        hint = 'nexride_user';
    end if;
    if coalesce(cardinality(p_extra_ids), 0) > 0
       and (p_points is null or jsonb_array_length(p_points) < 2) then
      raise exception using message = 'Wait for the route, then try again.', hint = 'nexride_user';
    end if;

    -- Main destination: from the main requests (or the route end).
    select destination_location_id::text into v_dest from ride_requests
    where id = any(coalesce(p_request_ids, '{}')) limit 1;

    select q2.pickup_location_id::text as pickup_id, nx_request_at(q2.travel_date, q2.departure_time) as at
    into v_first
    from ride_requests q2 where q2.id = any(v_all)
    order by nx_request_at(q2.travel_date, q2.departure_time) limit 1;

    if v_dest is null then
      raise exception using message = 'Choose at least one Passenger going your way.', hint = 'nexride_user';
    end if;

    insert into rides (driver_id, vehicle_id, pickup_location, destination,
                       pickup_location_id, destination_location_id, departure_time,
                       available_seats, fare, distance_km, status, notes, route_points)
    values (v_me, p_vehicle,
            coalesce(nx_place_name(v_first.pickup_id), 'Pickup'),
            coalesce(nx_place_name(v_dest), 'Destination'),
            v_first.pickup_id, v_dest, v_first.at,
            v_cap, 1, p_distance_km, 'available',
            'Created from Pick Up Requests.', p_points)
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
  v_trip := coalesce(v_ride.trip_fare, nx_trip_fare(v_ride.distance_km));
  -- n = Passengers already on the ride + everyone chosen now.
  v_n := nx_ride_pax(v_ride.id) + v_seats;
  v_pts := coalesce(v_ride.route_points, p_points);

  for q in
    select q3.*, nx_request_at(q3.travel_date, q3.departure_time) as at,
           (q3.id = any(coalesce(p_extra_ids, '{}'))) as is_extra,
           pk.latitude::double precision as plat, pk.longitude::double precision as plng,
           dp.latitude::double precision as dlat, dp.longitude::double precision as dlng
    from ride_requests q3
    left join campus_locations pk on pk.id::text = q3.pickup_location_id::text
    left join campus_locations dp on dp.id::text = q3.destination_location_id::text
    where q3.id = any(v_all)
    order by nx_request_at(q3.travel_date, q3.departure_time)
  loop
    v_km := null;
    if q.is_extra then
      select * into ha from nx_route_hit(v_pts, q.plat, q.plng);
      select * into hb from nx_route_hit(v_pts, q.dlat, q.dlng);
      if ha.off_m is null or hb.off_m is null or ha.off_m > 500 or hb.off_m > 500
         or hb.along_m <= ha.along_m then
        raise exception using
          message = coalesce(nx_first_name(q.passenger_id), 'A Passenger')
                    || '''s pickup or drop-off is not on your route any more. Pull down to refresh.',
          hint = 'nexride_user';
      end if;
      v_km := greatest(round((hb.along_m - ha.along_m) / 1000), 1);
      v_fare := nx_share(least(nx_trip_fare(v_km), v_trip), v_n);
      v_extra := v_extra + 1;
    else
      v_fare := nx_share(v_trip, v_n);
    end if;

    update ride_offers set status = 'cancelled'
    where request_id = q.id and driver_id = v_me and status = 'waiting';

    insert into ride_offers (ride_id, request_id, passenger_id, driver_id,
                             pickup_location_id, pickup_name, pickup_at, fare_shown,
                             dropoff_location_id, dropoff_name, own_km, along_route)
    values (v_ride.id, q.id, q.passenger_id, v_me, q.pickup_location_id::text,
            nx_place_name(q.pickup_location_id::text), q.at, v_fare,
            case when q.is_extra then q.destination_location_id::text end,
            case when q.is_extra then nx_place_name(q.destination_location_id::text) end,
            v_km, q.is_extra)
    returning id into v_offer;
    v_count := v_count + 1;

    begin
      perform nx_notify(q.passenger_id, 'Ride Offer from ' || v_name,
        v_name || ' can pick you up at ' || coalesce(nx_place_name(q.pickup_location_id::text), 'your pickup')
        || ', ' || ltrim(to_char(q.at at time zone 'Asia/Kuala_Lumpur', 'HH12:MI AM'), '0')
        || '. Your fare: RM ' || to_char(v_fare, 'FM990.00') || '. Confirm within 10 minutes.', 'ride_offer', null);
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
                       || case when v_count = 1 then '' else 's' end
                       || case when v_extra > 0 then ' (' || v_extra || ' Also On Your Way)' else '' end
                       || ' · ' || coalesce(nx_ride_route(v_ride.id), 'ride'),
                       'ride', v_ride.id::text,
                       jsonb_build_object('offers', v_count, 'along_route', v_extra), 'driver');

  return jsonb_build_object('ride_id', v_ride.id, 'offers', v_count, 'along_route', v_extra);
end $$;

revoke all on function public.send_ride_offer(uuid[], uuid, numeric, uuid, uuid[], jsonb) from public, anon;
grant execute on function public.send_ride_offer(uuid[], uuid, numeric, uuid, uuid[], jsonb) to authenticated;


-- ===========================================================================
-- 3. respond_ride_offer: same as Part 4 (item 52) + own KM on the booking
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

  -- Full-route Passengers: never more than the ride's current share.
  -- "Also On Your Way" Passengers: the fare shown (own KM).
  insert into bookings (ride_id, passenger_id, status, fare_locked, own_km)
  values (r.id, auth.uid(), 'accepted',
          case when o.own_km is null then least(coalesce(o.fare_shown, r.fare), r.fare)
               else coalesce(o.fare_shown, r.fare) end,
          o.own_km)
  returning id into v_book;

  update rides set available_seats = greatest(coalesce(available_seats, 0) - 1, 0) where id = r.id;

  update ride_offers set status = 'confirmed', responded_at = now(), booking_id = v_book where id = p_offer;
  update ride_offers set status = 'cancelled'
  where passenger_id = auth.uid() and status = 'waiting' and id <> p_offer;
  if o.request_id is not null then
    update ride_requests set status = 'matched', matched_ride_id = r.id where id = o.request_id;
  end if;

  begin
    perform nx_ride_reshare(r.id);
  exception when others then
    raise warning 'reshare after offer confirm: %', sqlerrm;
  end;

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
-- 4. my_ride_offer: same as Part 4 + the extra Passenger's own fare and drop-off
-- ===========================================================================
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
      'pickup', o.pickup_name, 'pickup_at', o.pickup_at,
      'fare', case when o.own_km is null then least(coalesce(o.fare_shown, r.fare), r.fare) else coalesce(o.fare_shown, r.fare) end,
      'dropoff', o.dropoff_name, 'own_km', o.own_km,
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

revoke all on function public.my_ride_offer(uuid) from public, anon;
grant execute on function public.my_ride_offer(uuid) to authenticated;

notify pgrst, 'reload schema';
