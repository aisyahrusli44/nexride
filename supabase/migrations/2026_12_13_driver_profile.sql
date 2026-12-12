-- ===========================================================================
-- Item 18: Driver Profile (seen by passengers)
-- get_driver_public_profile(p_driver_id) returns ONLY public driver info:
--   name, photo, verified-since date, rating, rides given, avg people,
--   eco level, car model/colour/seats, top review tags, latest 2 reviews
--   (no reviewer identity).
-- The plate number is returned ONLY when the signed-in user has an
-- ACCEPTED booking on one of this driver's rides.
-- Never returned: phone, email, licence, grant, face photo or any
-- verification document.
-- Safe to run more than once. Adds no table or column.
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
  v_score       double precision;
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

  -- Completed trips and eco score (same rule as eco_level()).
  select
    count(*)::integer,
    coalesce(sum(
      1.0 / (1 + (
        select count(*) from bookings b
        where b.ride_id = r.id and b.status = 'accepted'
      ))
    ), 0)::double precision
    into v_trips, v_score
  from rides r
  where r.driver_id = p_driver_id
    and r.status = 'completed';

  v_eco := case
    when v_trips >= 20 and v_score / v_trips <= 1.0 / 4 + 1e-6 then 3
    when v_trips >= 10 and v_score / v_trips <= 1.0 / 3 + 1e-6 then 2
    when v_trips >= 3  and v_score / v_trips <= 1.0 / 2 + 1e-6 then 1
    else 0
  end;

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
    'avg_people',     case when v_trips > 0 and v_score > 0
                           then round((v_trips / v_score)::numeric, 1)
                      end,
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

-- Test (as a signed-in user in the app, or replace the id):
-- select public.get_driver_public_profile('<driver uuid>');
