-- ===========================================================================
-- NexRide, item 44: trip fixes
--
--   1. set_trip_status(): clear, friendly errors only
--      - "Start Trip" is allowed from 30 min before departure; earlier gives
--        "You can start this trip from 7:00 AM (30 min before departure)."
--      - the older start_ride() / complete_ride() are still used, but if
--        they refuse (or are missing) the step is done here instead, so the
--        driver never sees a raw database error
--      - every message meant for the user carries HINT 'nexride_user'; the
--        app shows only those and a short general message for anything else
--   2. Driver profile: car plate shown BEFORE booking too, so a passenger
--      can check the car is the right one (phone number stays hidden; it is
--      only in the trip screens after the booking is accepted)
--
-- Needs 2026_12_14_trip_flow.sql (already run). No new table or column.
-- Run once in the SQL Editor. Safe to run again.
-- ===========================================================================


-- ===========================================================================
-- 1. set_trip_status
-- ===========================================================================
create or replace function public.set_trip_status(p_ride uuid, p_status text)
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_order constant text[] := array['scheduled', 'on_the_way', 'arrived', 'started', 'completed'];
  r       rides%rowtype;
  v_cur   int;
  v_next  int;
  v_name  text;
  v_title text;
  v_body  text;
  v_route text;
  v_from  timestamptz;
  b       record;
begin
  select * into r from rides where id = p_ride for update;
  if not found then
    raise exception using message = 'This ride could not be found.', hint = 'nexride_user';
  end if;
  if r.driver_id is distinct from auth.uid() then
    raise exception using message = 'Only the driver of this ride can do this.', hint = 'nexride_user';
  end if;
  if r.trip_status in ('cancelled', 'expired') or r.status in ('cancelled', 'expired') then
    raise exception using message = 'This ride was cancelled or has expired.', hint = 'nexride_user';
  end if;

  v_cur  := coalesce(array_position(v_order, r.trip_status), 1);
  v_next := array_position(v_order, p_status);
  if v_next is null then
    raise exception using message = 'Something went wrong. Please try again.', hint = 'nexride_user';
  end if;
  if v_next = v_cur then
    return jsonb_build_object('trip_status', r.trip_status, 'changed', false);
  end if;
  if v_next <> v_cur + 1 then
    raise exception using
      message = 'This trip has already moved on. Pull down to refresh.', hint = 'nexride_user';
  end if;

  if p_status = 'on_the_way' then
    -- Not too early: from 30 min before departure (Malaysia time in the message).
    v_from := r.departure_time - interval '30 minutes';
    if now() < v_from then
      raise exception using
        message = 'You can start this trip from '
                  || ltrim(to_char(v_from at time zone 'Asia/Kuala_Lumpur', 'HH12:MI AM'), '0')
                  || ' (30 min before departure).',
        hint = 'nexride_user';
    end if;
    if not exists (
      select 1 from bookings where ride_id = p_ride and status in ('accepted', 'completed')
    ) then
      raise exception using
        message = 'Accept a passenger before you start the trip.', hint = 'nexride_user';
    end if;

    if r.started_at is null then
      begin
        perform public.start_ride(p_ride_id => p_ride);
      exception when others then
        raise warning 'start_ride refused (%), starting here instead', sqlerrm;
      end;
    end if;
    update rides set trip_status   = 'on_the_way',
                     started_at    = coalesce(started_at, now()),
                     on_the_way_at = coalesce(on_the_way_at, now())
    where id = p_ride;

  elsif p_status = 'arrived' then
    update rides set trip_status = 'arrived', arrived_at = now() where id = p_ride;

  elsif p_status = 'started' then
    update rides set trip_status = 'started', started_at = now() where id = p_ride;

  elsif p_status = 'completed' then
    if r.status is distinct from 'completed' then
      begin
        perform public.complete_ride(p_ride_id => p_ride);
      exception when others then
        raise warning 'complete_ride refused (%), completing here instead', sqlerrm;
        update bookings set status = 'completed'
        where ride_id = p_ride and status = 'accepted';
        update rides set status = 'completed' where id = p_ride;
      end;
    end if;
    update rides set trip_status = 'completed',
                     completed_at = coalesce(completed_at, now())
    where id = p_ride;
  end if;

  -- Tell every accepted passenger (bell + push). Never blocks the step.
  begin
    v_name  := coalesce(nx_first_name(r.driver_id), 'Your driver');
    v_route := coalesce(nx_ride_route(p_ride), 'Your trip');
  exception when others then
    v_name  := 'Your driver';
    v_route := 'Your trip';
  end;
  v_title := case p_status
    when 'on_the_way' then v_name || ' is on the way'
    when 'arrived'    then v_name || ' has arrived'
    when 'started'    then 'Your trip has started'
    when 'completed'  then 'You''ve arrived'
  end;
  v_body := case p_status
    when 'on_the_way' then 'Pickup at ' || coalesce(r.pickup_location, 'your pickup') || '. Tap to track the car.'
    when 'arrived'    then 'Meet ' || v_name || ' at ' || coalesce(r.pickup_location, 'the pickup') || '.'
    when 'started'    then v_route || '. Tap to follow the trip.'
    when 'completed'  then 'Tap to pay and rate ' || v_name || '.'
  end;

  for b in
    select id, passenger_id from bookings
    where ride_id = p_ride and status in ('accepted', 'completed')
  loop
    begin
      perform nx_notify(b.passenger_id, v_title, v_body, 'trip_' || p_status, b.id);
    exception when others then
      raise warning 'set_trip_status notify failed: %', sqlerrm;
    end;
    begin
      perform nx_push(
        array[b.passenger_id], v_title, v_body,
        'trip_' || p_status, 'booking',
        case when p_status = 'completed' then 'arrived' else 'track' end,
        b.id::text, false, 'android'
      );
    exception when others then
      raise warning 'set_trip_status push failed: %', sqlerrm;
    end;
  end loop;

  return jsonb_build_object('trip_status', p_status, 'changed', true);
end;
$$;

revoke all on function public.set_trip_status(uuid, text) from public, anon;
grant execute on function public.set_trip_status(uuid, text) to authenticated;


-- ===========================================================================
-- 2. get_driver_public_profile: same as item 39, plate always returned
-- ===========================================================================
create or replace function public.get_driver_public_profile(p_driver_id uuid)
returns json
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_name        text;
  v_avatar      text;
  v_since       timestamptz;
  v_avg         numeric;
  v_count       integer;
  v_trips       integer;
  v_points      numeric;
  v_eco         integer;
  v_vehicle_id  uuid;
  v_model       text;
  v_color       text;
  v_plate       text;
  v_seats       integer;
  v_tags        json;
  v_reviews     json;
begin
  if auth.uid() is null then
    raise exception 'Not signed in';
  end if;

  select p.full_name, p.avatar_url
    into v_name, v_avatar
  from profiles p
  where p.id = p_driver_id;

  if not found then
    return null;
  end if;

  -- Driving on NexRide since: first approved verification.
  select min(coalesce(dv.reviewed_at, dv.created_at))
    into v_since
  from driver_verifications dv
  where dv.user_id = p_driver_id
    and dv.status = 'approved';

  -- Ratings received as a driver (ratee is the driver of that ride).
  select round(avg(rt.stars)::numeric, 1), count(*)::integer
    into v_avg, v_count
  from ratings rt
  join rides r on r.id = rt.ride_id
  where rt.ratee_id = p_driver_id
    and r.driver_id = p_driver_id;

  -- Rides given, and Eco Points / level from driver_eco_stats() (item 39).
  select count(*)::integer
    into v_trips
  from rides r
  where r.driver_id = p_driver_id
    and r.status = 'completed';

  select s.points_30d,
         case s.level when 'starter' then 1 when 'advocate' then 2
                      when 'champion' then 3 else 0 end
    into v_points, v_eco
  from public.driver_eco_stats(p_driver_id) s;

  -- Car: latest approved verification's vehicle, else latest ride's
  -- vehicle, else any vehicle the driver owns.
  select dv.vehicle_id into v_vehicle_id
  from driver_verifications dv
  where dv.user_id = p_driver_id
    and dv.status = 'approved'
    and dv.vehicle_id is not null
  order by coalesce(dv.reviewed_at, dv.created_at) desc
  limit 1;

  if v_vehicle_id is null then
    select r.vehicle_id into v_vehicle_id
    from rides r
    where r.driver_id = p_driver_id and r.vehicle_id is not null
    order by r.created_at desc
    limit 1;
  end if;

  if v_vehicle_id is null then
    select v.id into v_vehicle_id
    from vehicles v
    where v.owner_id = p_driver_id
    order by v.created_at desc
    limit 1;
  end if;

  if v_vehicle_id is not null then
    select v.vehicle_model, v.color, v.registration_number, v.seat_capacity
      into v_model, v_color, v_plate, v_seats
    from vehicles v
    where v.id = v_vehicle_id;
  end if;

  -- Top 4 tags with counts.
  select coalesce(json_agg(json_build_object('tag', t.tag, 'count', t.n)
                           order by t.n desc, t.tag), '[]'::json)
    into v_tags
  from (
    select tag, count(*)::integer as n
    from ratings rt
    join rides r on r.id = rt.ride_id
    cross join lateral jsonb_array_elements_text(
      coalesce(to_jsonb(rt.tags), '[]'::jsonb)
    ) as tag
    where rt.ratee_id = p_driver_id
      and r.driver_id = p_driver_id
    group by tag
    order by n desc, tag
    limit 4
  ) t;

  -- Latest 2 reviews, anonymous (no rater id or name).
  select coalesce(json_agg(json_build_object(
           'stars', x.stars,
           'comment', x.comment,
           'tags', x.tags,
           'created_at', x.created_at
         ) order by x.created_at desc), '[]'::json)
    into v_reviews
  from (
    select rt.stars, rt.comment,
           coalesce(to_jsonb(rt.tags), '[]'::jsonb) as tags,
           rt.created_at
    from ratings rt
    join rides r on r.id = rt.ride_id
    where rt.ratee_id = p_driver_id
      and r.driver_id = p_driver_id
    order by rt.created_at desc
    limit 2
  ) x;

  return json_build_object(
    'name',           v_name,
    'avatar_url',     v_avatar,
    'verified_since', v_since,
    'avg_rating',     v_avg,
    'rating_count',   coalesce(v_count, 0),
    'rides_given',    coalesce(v_trips, 0),
    'eco_points_30d', coalesce(v_points, 0),
    'eco_level',      v_eco,
    'car_model',      v_model,
    'car_color',      v_color,
    'seats',          v_seats,
    'plate',          v_plate,   -- shown before booking (safety, item 44)
    'top_tags',       v_tags,
    'recent_reviews', v_reviews
  );
end;
$$;

revoke all on function public.get_driver_public_profile(uuid) from public, anon;
grant execute on function public.get_driver_public_profile(uuid) to authenticated;


notify pgrst, 'reload schema';


-- ===========================================================================
-- How to check (as the SQL Editor sees every ride):
-- ===========================================================================
-- What would block "Start Trip" for a ride:
--   select r.id, r.status, r.trip_status, r.departure_time,
--          r.departure_time - interval '30 minutes' as can_start_from,
--          (select count(*) from bookings b where b.ride_id = r.id
--             and b.status in ('accepted','completed')) as accepted
--   from public.rides r order by r.departure_time desc limit 10;
