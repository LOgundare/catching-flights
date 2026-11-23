-- Catching Flights V4.5.1: every account gets a profile automatically.
-- Fixes: insert or update on table "friendships" violates foreign key constraint "friendships_requester_fkey"
-- (that happens when someone who never chose a username sends a friend request).
-- Run once in Supabase > SQL Editor. Safe to run more than once. No deploy needed for the fix itself.

-- 1. New sign-ups get a starter profile (username like traveler_1a2b3c4d5e6f, name "Traveler").
--    They can change both in Me > Profile, privacy & postcards. This never blocks a sign-up, even if something goes wrong.
CREATE OR REPLACE FUNCTION public.cf_handle_new_user() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  BEGIN
    INSERT INTO public.profiles (id, username, display_name)
    VALUES (NEW.id, 'traveler_' || substr(replace(NEW.id::text, '-', ''), 1, 12), 'Traveler')
    ON CONFLICT DO NOTHING;
  EXCEPTION WHEN others THEN NULL;
  END;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.cf_handle_new_user() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS cf_on_auth_user_created ON auth.users;
CREATE TRIGGER cf_on_auth_user_created AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION public.cf_handle_new_user();

-- 2. Accounts that already exist without a profile get one now.
INSERT INTO public.profiles (id, username, display_name)
SELECT u.id, 'traveler_' || substr(replace(u.id::text, '-', ''), 1, 12), 'Traveler'
FROM auth.users u
WHERE NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = u.id)
ON CONFLICT DO NOTHING;
