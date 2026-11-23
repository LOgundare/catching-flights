-- Catching Flights V4.3.8: let people create their profile from Profile & privacy settings.
-- Safe to run more than once. Run after PROFILE_SETTINGS_MIGRATION.sql.
-- Before: the save only updated an existing profile, so anyone without one got "Profile not found".
-- Now: it creates the profile the first time, then updates it after that.
-- Also matches the profiles table rules: username 3 to 24 characters, display name 1 to 40.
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
  IF uname IS NULL OR uname !~ '^[a-z][a-z0-9_]{2,23}$' THEN
    RAISE EXCEPTION 'Username must be 3 to 24 characters, start with a letter, and use only lowercase letters, numbers or underscores';
  END IF;
  IF dname = '' THEN dname := uname; END IF;
  IF length(dname) > 40 THEN RAISE EXCEPTION 'Display name must be 40 characters or fewer'; END IF;
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(uname, 0));
  IF EXISTS (SELECT 1 FROM public.profiles WHERE lower(username) = uname AND id <> uid) THEN
    RAISE EXCEPTION 'That username is already taken';
  END IF;
  INSERT INTO public.profiles (id, username, display_name, cf_email_discoverable)
  VALUES (uid, uname, dname, coalesce(email_discoverable, false))
  ON CONFLICT (id) DO UPDATE
    SET username = EXCLUDED.username,
        display_name = EXCLUDED.display_name,
        cf_email_discoverable = EXCLUDED.cf_email_discoverable;
END;
$$;
REVOKE ALL ON FUNCTION public.cf_update_my_profile(text,text,boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cf_update_my_profile(text,text,boolean) TO authenticated;
COMMIT;
