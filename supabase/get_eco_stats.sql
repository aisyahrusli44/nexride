-- Eco Driver Badge: stats for any driver, so the badge can be shown next to
-- their name (like a verified tick).
--
-- Run this once in Supabase: Dashboard -> SQL Editor -> New query -> paste -> Run.
--
-- Returns only two numbers (no passenger names or booking details):
--   trips     = completed rides as driver
--   score_sum = sum of 1 / (people in the car) per trip, driver included
-- The app works out the level from these, exactly like EcoStats.level,
-- so the badge goes up or down automatically after every trip.

create or replace function public.get_eco_stats(p_driver_id uuid)
returns table (trips integer, score_sum double precision)
language sql
stable
security definer
set search_path = public
as $$
  select
    count(*)::integer as trips,
    coalesce(sum(
      1.0 / (1 + (
        select count(*)
        from bookings b
        where b.ride_id = r.id
          and b.status = 'accepted'
      ))
    ), 0)::double precision as score_sum
  from rides r
  where r.driver_id = p_driver_id
    and r.status = 'completed';
$$;

revoke all on function public.get_eco_stats(uuid) from public, anon;
grant execute on function public.get_eco_stats(uuid) to authenticated;
