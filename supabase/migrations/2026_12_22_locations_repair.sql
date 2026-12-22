-- ===========================================================================
-- NexRide, item 42: one-time repair of Locations (campus_locations)
--
-- Makes every place findable in the admin Locations page and in the app's
-- location pickers:
--   - location_name: trimmed, single spaces, curly apostrophes made straight
--   - location_code: trimmed, no spaces, capitals, empty → null
--   - campus: exactly KSAS, KSAJS or OTHER (the app's picker only lists these
--     three values; a place saved as 'ksas ', 'Town', 'Other'... was shown in
--     the admin page but missing from the app)
--
-- No new table or column. Safe to run again. A row whose cleaned name would
-- clash with another place (unique name) is left as it is and listed in the
-- output, so nothing fails halfway.
-- ===========================================================================

do $$
declare
  v_type  text;   -- type of campus_locations.campus (text or an enum)
  r       record;
  v_name  text;
  v_code  text;
  v_area  text;
  v_fixed int := 0;
  v_skip  int := 0;
begin
  select format_type(a.atttypid, a.atttypmod) into v_type
  from pg_attribute a
  where a.attrelid = 'public.campus_locations'::regclass
    and a.attname = 'campus' and not a.attisdropped;

  for r in
    select id, campus::text as campus, location_name, location_code
    from public.campus_locations
  loop
    v_name := regexp_replace(
                translate(coalesce(r.location_name, ''), '’‘`´', ''''''''''),
                '\s+', ' ', 'g');
    v_name := btrim(v_name);
    v_code := nullif(upper(regexp_replace(coalesce(r.location_code, ''), '\s+', '', 'g')), '');
    v_area := case upper(btrim(coalesce(r.campus, '')))
                when 'KSAS'  then 'KSAS'
                when 'KSAJS' then 'KSAJS'
                else 'OTHER'
              end;

    if v_name = '' then
      continue;   -- never blank a name
    end if;

    if v_name is distinct from r.location_name
       or v_code is distinct from r.location_code
       or v_area is distinct from r.campus then
      begin
        execute format(
          'update public.campus_locations
              set location_name = $1, location_code = $2, campus = $3::%s
            where id = $4', v_type)
        using v_name, v_code, v_area, r.id;
        v_fixed := v_fixed + 1;
      exception when unique_violation or check_violation then
        v_skip := v_skip + 1;
        raise notice 'Skipped "%" (%): it would clash with another place. Edit it in Locations.',
          r.location_name, r.id;
      end;
    end if;
  end loop;

  raise notice 'Locations repaired: %, skipped: %', v_fixed, v_skip;
end $$;

notify pgrst, 'reload schema';

-- Check: every place should now be KSAS / KSAJS / OTHER with a clean name.
-- select campus, location_name, location_code from public.campus_locations
-- where campus::text not in ('KSAS', 'KSAJS', 'OTHER')
--    or location_name <> btrim(regexp_replace(location_name, '\s+', ' ', 'g'));
--   → 0 rows
