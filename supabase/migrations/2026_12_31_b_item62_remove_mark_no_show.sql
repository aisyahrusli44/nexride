-- ===========================================================================
-- Item 62 – Remove "Mark No-show" (Driver · Live Trip)
-- The button is gone from the app. The server function stays in the database
-- (old No-show records keep working) but nobody can call it from the app.
-- Safe to run again.
-- ===========================================================================
revoke all on function public.mark_no_show(uuid) from public, anon, authenticated;

notify pgrst, 'reload schema';
