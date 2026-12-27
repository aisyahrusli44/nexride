-- ===========================================================================
-- Item 57b: Places Around The Route become searchable.
-- When a Driver publishes a ride, the Google places shown in Places Around
-- The Route are saved to campus_locations (once, by Google place id), so the
-- Passenger place picker (which only searches campus_locations) finds them.
-- Run AFTER 2026_12_29_a_item57_places_segments_seats.sql. Safe to run again.
--
-- New column: campus_locations.google_place_id (unique when set). No new tables.
-- ===========================================================================

alter table public.campus_locations add column if not exists google_place_id text;
create unique index if not exists campus_locations_google_place_id_key
  on public.campus_locations (google_place_id) where google_place_id is not null;

-- Saves the Google places of one route. p_places = [{place_id, name, lat, lng}, …].
-- Skips: places already saved (same Google id), places hidden by the Admin
-- (in campus_locations or suggested_places), and a NexRide place with the same
-- name within about 50 m. Returns how many were added.
create or replace function public.save_route_places(p_places jsonb)
returns integer
language plpgsql security definer set search_path = public
as $$
declare
  p      jsonb;
  v_pid  text;
  v_name text;
  v_lat  double precision;
  v_lng  double precision;
  v_area text;
  v_type text;
  v_n    integer := 0;
begin
  if auth.uid() is null then
    raise exception using message = 'Please sign in first.', hint = 'nexride_user';
  end if;
  if p_places is null or jsonb_typeof(p_places) <> 'array' then
    return 0;
  end if;

  select format_type(a.atttypid, a.atttypmod) into v_type
  from pg_attribute a
  where a.attrelid = 'public.campus_locations'::regclass and a.attname = 'campus' and not a.attisdropped;

  for p in select * from jsonb_array_elements(p_places) limit 40 loop
    v_pid  := nullif(btrim(coalesce(p->>'place_id', '')), '');
    v_name := regexp_replace(btrim(coalesce(p->>'name', '')), '\s+', ' ', 'g');
    begin
      v_lat := (p->>'lat')::double precision;
      v_lng := (p->>'lng')::double precision;
    exception when others then
      continue;
    end;
    if v_pid is null or v_name = '' or length(v_name) > 80 or v_lat is null or v_lng is null then
      continue;
    end if;
    if v_lat not between 1.0 and 7.5 or v_lng not between 99.5 and 104.8 then
      continue;
    end if;

    -- Already saved (also hidden ones), or hidden by the Admin as a Google place.
    if exists (select 1 from campus_locations where google_place_id = v_pid)
       or exists (select 1 from suggested_places where google_place_id = v_pid and is_hidden) then
      continue;
    end if;
    -- A NexRide place with the same name close by (hidden or not).
    if exists (select 1 from campus_locations c
               where lower(c.location_name) = lower(v_name)
                 and c.latitude is not null and c.longitude is not null
                 and abs(c.latitude - v_lat) < 0.00045 and abs(c.longitude - v_lng) < 0.00045) then
      continue;
    end if;

    -- Area of the nearest place within about 1.5 KM, else Town (OTHER).
    select upper(btrim(c.campus::text)) into v_area
    from campus_locations c
    where c.latitude is not null and c.longitude is not null
      and abs(c.latitude - v_lat) < 0.015 and abs(c.longitude - v_lng) < 0.015
    order by (c.latitude - v_lat) ^ 2 + (c.longitude - v_lng) ^ 2
    limit 1;
    if v_area is null or v_area not in ('KSAS', 'KSAJS') then
      v_area := 'OTHER';
    end if;

    begin
      execute format(
        'insert into public.campus_locations
           (campus, location_name, latitude, longitude, is_active, is_hidden, created_by, google_place_id)
         values ($1::%s, $2, $3, $4, true, false, $5, $6)
         on conflict do nothing', coalesce(v_type, 'text'))
      using v_area, v_name, v_lat, v_lng, auth.uid(), v_pid;
      if found then
        v_n := v_n + 1;
        update suggested_places set status = 'added' where google_place_id = v_pid and status = 'pending';
      end if;
    exception when others then
      raise warning 'save_route_places %: %', v_pid, sqlerrm;
    end;
  end loop;
  return v_n;
end $$;
revoke all on function public.save_route_places(jsonb) from public, anon;
grant execute on function public.save_route_places(jsonb) to authenticated;

-- Hiding a saved Google place also hides it as a Google place (and back).
create or replace function public.admin_set_place_hidden(p_kind text, p_id text, p_hidden boolean)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  v_name text;
  v_pid  text;
begin
  if not nx_is_admin_user() then
    raise exception using message = 'Admins only.', hint = 'nexride_user';
  end if;
  if p_kind = 'nexride' then
    update campus_locations
    set is_hidden = p_hidden,
        is_active = case when p_hidden then false
                         else (latitude is not null and longitude is not null) end
    where id::text = p_id
    returning location_name, google_place_id into v_name, v_pid;
    if v_pid is not null then
      update suggested_places set is_hidden = p_hidden where google_place_id = v_pid;
    end if;
  elsif p_kind = 'google' then
    update suggested_places
    set is_hidden = p_hidden,
        status = case when p_hidden then 'ignored' when status = 'ignored' then 'pending' else status end
    where id::text = p_id or google_place_id = p_id
    returning name, google_place_id into v_name, v_pid;
    if v_pid is not null then
      update campus_locations
      set is_hidden = p_hidden,
          is_active = case when p_hidden then false
                           else (latitude is not null and longitude is not null) end
      where google_place_id = v_pid;
    end if;
  else
    raise exception using message = 'Unknown place type.', hint = 'nexride_user';
  end if;
  if v_name is null then
    raise exception using message = 'This place could not be found.', hint = 'nexride_user';
  end if;
  perform log_activity('place',
    case when p_hidden then 'Hid place: ' else 'Unhid place: ' end || v_name,
    'place', p_id, jsonb_build_object('kind', p_kind, 'hidden', p_hidden));
end $$;
revoke all on function public.admin_set_place_hidden(text, text, boolean) from public, anon;
grant execute on function public.admin_set_place_hidden(text, text, boolean) to authenticated;

notify pgrst, 'reload schema';
