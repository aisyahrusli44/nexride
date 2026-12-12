-- ===========================================================================
-- NexRide - item 32: old SOS rows in the reports table
--
-- Before SOS alerts had their own table, an SOS was also saved as a report
-- ("SOS alert ..."). Those rows still count as open reports in admin_stats.
-- This file does NOT delete them. It marks them status = 'moved_to_sos' so
-- they never count as open reports again.
--
-- Run in the Supabase SQL editor in THREE separate runs (Part 1, Part 2,
-- Part 3), because a new enum value can't be used in the same run that adds it.
-- No new tables or columns. Safe to run more than once.
-- ===========================================================================


-- ===========================================================================
-- PART 1 - CHECK (read only). Run this first and look at the result.
-- Shows the old SOS rows in reports and the matching sos_alerts row (same
-- user, within 10 minutes). sos_alert_id empty = no matching SOS alert.
-- ===========================================================================
select r.id            as report_id,
       r.status        as report_status,
       r.created_at    as reported_at,
       left(r.details, 60) as details,
       s.id            as sos_alert_id,
       s.status        as sos_status,
       s.created_at    as sos_at
from public.reports r
left join lateral (
  select a.id, a.status, a.created_at
  from public.sos_alerts a
  where a.user_id = r.reporter_id
    and a.created_at between r.created_at - interval '10 minutes'
                         and r.created_at + interval '10 minutes'
  order by abs(extract(epoch from a.created_at - r.created_at))
  limit 1
) s on true
where lower(trim(coalesce(r.details, ''))) like 'sos alert%'
order by r.created_at;


-- ===========================================================================
-- PART 2 - Allow the status value 'moved_to_sos'.
-- Works whether reports.status is an enum or a text column with a CHECK.
-- ===========================================================================
do $$
declare
  c record;
  def text;
  enum_name text;
begin
  select udt_name into enum_name
  from information_schema.columns
  where table_schema = 'public' and table_name = 'reports'
    and column_name = 'status' and data_type = 'USER-DEFINED';

  if enum_name is not null then
    execute format('alter type public.%I add value if not exists %L',
                   enum_name, 'moved_to_sos');
    raise notice 'reports: added moved_to_sos to enum %', enum_name;
    return;
  end if;

  for c in
    select conname, pg_get_constraintdef(oid) as d
    from pg_constraint
    where contype = 'c'
      and conrelid = 'public.reports'::regclass
      and pg_get_constraintdef(oid) ilike '%status%'
      and pg_get_constraintdef(oid) ilike '%ARRAY[%'
  loop
    if c.d ilike '%''moved_to_sos''%' then
      raise notice 'reports: % already allows moved_to_sos', c.conname;
      continue;
    end if;
    def := regexp_replace(c.d, 'ARRAY\[', 'ARRAY[''moved_to_sos''::text, ');
    execute format('alter table public.reports drop constraint %I', c.conname);
    execute format('alter table public.reports add constraint %I %s', c.conname, def);
    raise notice 'reports: % is now %', c.conname, def;
  end loop;
end $$;


-- ===========================================================================
-- PART 3 - Mark the old SOS rows, and turn on realtime for reports so the
-- sidebar badge updates the moment a report is resolved.
-- ===========================================================================
update public.reports
set status = 'moved_to_sos'
where lower(trim(coalesce(details, ''))) like 'sos alert%'
  and status::text <> 'moved_to_sos';

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public' and tablename = 'reports'
  ) then
    execute 'alter publication supabase_realtime add table public.reports';
    raise notice 'reports added to supabase_realtime';
  end if;
end $$;

notify pgrst, 'reload schema';

-- After Part 3, this should return 0 rows:
-- select id, status from public.reports
-- where status::text = 'open' and lower(details) like 'sos alert%';
