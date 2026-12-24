-- ===========================================================================
-- NexRide, item 52 · last file: the EXISTING cron job also runs the new ticks
--
--   cron 'nexride-expire-stale' keeps calling public.expire_stale_items().
--   That wrapper now also runs:
--     · nx_payment_tick()   Part 2: +30 min / +1 h reminders, +2 h overdue
--     · nx_offer_tick()     Part 4: ride offers expire after 10 minutes
--     · SOS clean-up        Part 5: alerts left active for 24 h stop sharing
--   No new cron job is created.
--
-- Run LAST, after Parts 1–7. Safe to run again.
-- ===========================================================================

create or replace function public.expire_stale_items()
returns jsonb
language plpgsql security definer set search_path = public
as $$
declare
  v_result  jsonb := '{}'::jsonb;
  v_deleted int := 0;
  v_part    jsonb;
begin
  -- 1. The original expiry job (rides, bookings, requests).
  begin
    v_result := coalesce(public.nx_expire_stale_base(), '{}'::jsonb);
  exception when others then
    raise warning 'nx_expire_stale_base: %', sqlerrm;
  end;

  -- 2. Location history: 24 h after the trip ends (item 38).
  begin
    delete from ride_locations l
    using rides r
    where r.id = l.ride_id
      and (
        (r.trip_status = 'completed' and coalesce(r.completed_at, l.updated_at) < now() - interval '24 hours')
        or (r.trip_status in ('cancelled', 'expired') and l.updated_at < now() - interval '24 hours')
      );
    get diagnostics v_deleted = row_count;
    v_result := v_result || jsonb_build_object('trip_locations_deleted', v_deleted);
  exception when others then
    raise warning 'ride_locations clean-up: %', sqlerrm;
  end;

  -- 3. Payment reminders / overdue (Part 2).
  begin
    v_part := public.nx_payment_tick();
    v_result := v_result || jsonb_build_object('payments', v_part);
  exception when others then
    raise warning 'nx_payment_tick: %', sqlerrm;
  end;

  -- 4. Ride offers older than 10 minutes expire (Part 4).
  begin
    v_part := public.nx_offer_tick();
    v_result := v_result || jsonb_build_object('offers', v_part);
  exception when others then
    raise warning 'nx_offer_tick: %', sqlerrm;
  end;

  -- 5. SOS alerts still active after 24 h: stop the public live link (Part 5).
  begin
    update sos_alerts set share_token = null
    where coalesce(status, 'active') = 'active'
      and share_token is not null
      and created_at < now() - interval '24 hours';
    get diagnostics v_deleted = row_count;
    v_result := v_result || jsonb_build_object('sos_links_closed', v_deleted);
  exception when others then
    raise warning 'SOS clean-up: %', sqlerrm;
  end;

  return v_result;
end;
$$;

revoke all on function public.expire_stale_items() from public, anon, authenticated;

-- Check the job is still scheduled (should list nexride-expire-stale):
--   select jobname, schedule, command from cron.job;
-- Run it once by hand:
--   select public.expire_stale_items();

notify pgrst, 'reload schema';
