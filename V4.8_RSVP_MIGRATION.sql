-- Catching Flights V4.8: allow the optional "maybe" RSVP response.
-- Your test branch and live site share one Supabase database, so this applies to both.
-- Safe for the live app: older versions never send "maybe". Safe to run more than once.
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
-- Tell the organizer when someone answers Maybe (before this, only going/declined notified).
CREATE OR REPLACE FUNCTION public.cf_on_trip_member() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE t record;
BEGIN
  SELECT id, owner, title INTO t FROM public.shared_trips WHERE id = NEW.trip_id;
  IF NOT FOUND THEN RETURN NEW; END IF;
  IF TG_OP = 'INSERT' THEN
    PERFORM public.cf_notify(NEW.user_id, t.owner, 'trip_invite', t.id, jsonb_build_object('title', t.title));
  ELSIF NEW.status IS DISTINCT FROM OLD.status AND NEW.status IN ('going','declined','maybe') THEN
    PERFORM public.cf_notify(t.owner, NEW.user_id, 'trip_rsvp', t.id, jsonb_build_object('title', t.title, 'status', NEW.status));
  END IF;
  RETURN NEW;
END $$;
COMMIT;
