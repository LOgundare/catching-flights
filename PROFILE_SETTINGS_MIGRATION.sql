-- Run after FINAL_DATABASE_MIGRATION.sql. This migration is repeatable.
-- It allows an authenticated user to edit only their own public profile fields.
BEGIN;
CREATE OR REPLACE FUNCTION public.cf_update_my_profile(
  new_username text,
  new_display_name text,
  email_discoverable boolean
) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  uid uuid := auth.uid();
  uname text := lower(btrim(new_username));
  dname text := btrim(coalesce(new_display_name, ''));
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
  IF uname IS NULL OR uname !~ '^[a-z][a-z0-9_]{2,29}$' THEN
    RAISE EXCEPTION 'Username must be 3 to 30 characters, beginning with a letter, and contain only letters, numbers or underscores';
  END IF;
  IF length(dname) > 80 THEN RAISE EXCEPTION 'Display name is too long'; END IF;
  -- Serialize competing username updates to prevent case-insensitive duplicates.
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(uname, 0));
  IF EXISTS (SELECT 1 FROM public.profiles WHERE lower(username) = uname AND id <> uid) THEN
    RAISE EXCEPTION 'That username is already taken';
  END IF;
  UPDATE public.profiles
     SET username = uname, display_name = dname, cf_email_discoverable = coalesce(email_discoverable, false)
   WHERE id = uid;
  IF NOT FOUND THEN RAISE EXCEPTION 'Profile not found. Please sign out and back in.'; END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.cf_update_my_profile(text,text,boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cf_update_my_profile(text,text,boolean) TO authenticated;
COMMIT;
