-- ===========================================================================
-- NexRide, item 39: Eco Driver Badge with Eco Points
--
-- Replaces the old formula (average of 1 / people in the car, trip targets)
-- completely. Nothing is stored and there is no cron: everything is worked
-- out live from completed rides.
--
--   Eco Points for a trip = ride distance KM (rides.distance_km, the distance
--                           used for the fare) x passengers with an accepted
--                           booking (1 per booking; bookings have no seats
--                           column). Driver not counted. Driving alone = 0.
--   Only completed trips count. Badge = points in the last 30 days
--   (by completed_at).
--   0-24 none · 25-99 Eco Starter · 100-249 Eco Advocate · 250+ Eco Champion
--
--   1. nx_eco_level(points) / nx_eco_target(level)  helpers
--   2. driver_eco_stats(p_driver)                   the one source of truth
--   3. eco_level(p_driver)                          now uses the new points
--   4. get_driver_public_profile()                  eco_points_30d instead of
--                                                   avg_people
--   5. get_eco_stats() dropped (old formula)
--
-- Run once in the SQL Editor. Safe to run again.
-- ===========================================================================


-- ===========================================================================
-- 1. Helpers
-- ===========================================================================
create or replace function public.nx_eco_level(p_points numeric)
returns text
language sql immutable
as $$
  select case
    when p_points >= 250 then 'champion'
    when p_points >= 100 then 'advocate'
    when p_points >= 25  then 'starter'
    else 'none'
  end;
$$;

-- Points needed for a level ('none' = 0).
create or replace function public.nx_eco_target(p_level text)
returns numeric
language sql immutable
as $$
  select case p_level
    when 'starter'  then 25
    when 'advocate' then 100
    when 'champion' then 250
    else 0
  end::numeric;
$$;


-- ===========================================================================
-- 2. driver_eco_stats(p_driver): one row
-- ===========================================================================
drop function if exists public.driver_eco_stats(uuid);

create or replace function public.driver_eco_stats(p_driver uuid)
returns table (
  points_30d         numeric,   -- Eco Points, last 30 days (1 decimal)
  level              text,      -- none | starter | advocate | champion
  next_level         text,      -- next level, null at champion
  points_to_next     numeric,   -- points still needed for next_level
  expiring_points    numeric,   -- points from trips that leave the 30-day
                                -- window in the next 7 days
  expiring_in_days   integer,   -- days until the first of those expires
  level_after_expiry text,      -- level once those points are gone
  lifetime_km_saved  numeric,   -- all time: sum of KM x passengers
  seats_shared       integer    -- all time: passengers carried
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_now     timestamptz := now();
  v_pts     numeric;
  v_exp     numeric;
  v_first   timestamptz;
  v_life    numeric;
  v_seats   integer;
  v_level   text;
  v_next    text;
begin
  if auth.uid() is null then
    raise exception 'Not signed in';
  end if;

  with trips as (
    select
      coalesce(r.completed_at, r.departure_time) as done_at,
      coalesce(r.distance_km, 0)::numeric       as km,
      (select count(*) from bookings b
       where b.ride_id = r.id
         and b.status in ('accepted', 'completed'))::integer as pax
    from rides r
    where r.driver_id = p_driver
      and r.status = 'completed'
  )
  select
    coalesce(sum(km * pax) filter (where done_at > v_now - interval '30 days'), 0),
    coalesce(sum(km * pax) filter (where done_at >  v_now - interval '30 days'
                                     and done_at <= v_now - interval '23 days'), 0),
    min(done_at) filter (where done_at >  v_now - interval '30 days'
                           and done_at <= v_now - interval '23 days'
                           and km * pax > 0),
    coalesce(sum(km * pax), 0),
    coalesce(sum(pax), 0)::integer
  into v_pts, v_exp, v_first, v_life, v_seats
  from trips;

  v_pts   := round(v_pts, 1);
  v_exp   := round(v_exp, 1);
  v_level := nx_eco_level(v_pts);
  v_next  := case v_level
               when 'none'     then 'starter'
               when 'starter'  then 'advocate'
               when 'advocate' then 'champion'
             end;

  points_30d         := v_pts;
  level              := v_level;
  next_level         := v_next;
  points_to_next     := case when v_next is null then 0
                             else greatest(round(nx_eco_target(v_next) - v_pts, 1), 0) end;
  expiring_points    := v_exp;
  expiring_in_days   := case when v_first is null then null
                             else greatest(ceil(extract(epoch from
                                    (v_first + interval '30 days' - v_now)) / 86400)::integer, 0) end;
  level_after_expiry := nx_eco_level(v_pts - v_exp);
  lifetime_km_saved  := round(v_life, 1);
  seats_shared       := v_seats;
  return next;
end;
$$;

-- Any signed-in user (passengers see the driver's badge). Only numbers
-- come back: no passenger names, bookings or trips.
revoke all on function public.driver_eco_stats(uuid) from public, anon;
grant execute on function public.driver_eco_stats(uuid) to authenticated;


-- ===========================================================================
-- 3. eco_level(p_driver): 0 none, 1 Starter, 2 Advocate, 3 Champion
--    (same function the app already calls, now on Eco Points)
-- ===========================================================================
create or replace function public.eco_level(p_driver uuid)
returns integer
language sql
stable
security definer
set search_path = public
as $$
  select case s.level
    when 'starter'  then 1
    when 'advocate' then 2
    when 'champion' then 3
    else 0
  end
  from public.driver_eco_stats(p_driver) s;
$$;

grant execute on function public.eco_level(uuid) to authenticated;


-- ===========================================================================
-- 4. Driver public profile: eco_points_30d instead of avg_people
--    (same as 2026_12_13_driver_profile.sql, only the eco part changed)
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
  v_can_plate   boolean;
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

  -- Plate only after the driver accepted the viewer's booking.
  select exists (
    select 1
    from bookings b
    join rides r on r.id = b.ride_id
    where r.driver_id = p_driver_id
      and b.passenger_id = auth.uid()
      and b.status = 'accepted'
  ) or auth.uid() = p_driver_id
    into v_can_plate;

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
    'plate',          case when v_can_plate then v_plate end,
    'top_tags',       v_tags,
    'recent_reviews', v_reviews
  );
end;
$$;

revoke all on function public.get_driver_public_profile(uuid) from public, anon;
grant execute on function public.get_driver_public_profile(uuid) to authenticated;


-- ===========================================================================
-- 5. Old formula removed
-- ===========================================================================
drop function if exists public.get_eco_stats(uuid);


-- ===========================================================================
-- How to test (signed in as anyone, put a driver's id in <...>)
-- ===========================================================================
-- select * from public.driver_eco_stats('<driver uuid>');
-- select public.eco_level('<driver uuid>');
--
-- Check by hand: completed rides of the last 30 days with KM x passengers
-- select r.id, r.completed_at, r.distance_km,
--        (select count(*) from bookings b where b.ride_id = r.id
--           and b.status in ('accepted', 'completed')) as passengers
-- from rides r
-- where r.driver_id = '<driver uuid>' and r.status = 'completed'
-- order by r.completed_at desc;
