-- Catching Flights V4.8: allow the optional "maybe" RSVP response.
-- Run on the TEST Supabase project before testing Maybe.
-- Does not change the RSVP deadline: it is stored in shared_trips.plan (jsonb).
BEGIN;
DO $$
DECLARE r record;
BEGIN
  FOR r IN
    SELECT c.conname
    FROM pg_constraint c
    JOIN pg_class t ON t.oid = c.conrelid
    JOIN pg_namespace n ON n.oid = t.relnamespace
    WHERE n.nspname = 'public' AND t.relname = 'trip_members'
      AND c.contype = 'c'
      AND pg_get_constraintdef(c.oid) ~* 'status'
  LOOP
    EXECUTE format('ALTER TABLE public.trip_members DROP CONSTRAINT %I', r.conname);
  END LOOP;
END $$;
ALTER TABLE public.trip_members
  ADD CONSTRAINT trip_members_status_allowed
  CHECK (status IN ('invited','going','declined','maybe'));
COMMIT;
