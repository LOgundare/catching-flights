-- Catching Flights final release: run ONCE in Supabase SQL Editor as project admin.
-- Preserves existing rows and existing RLS. Do not run SETUP_SUPABASE.sql again.
BEGIN;
ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS cf_email_discoverable boolean NOT NULL DEFAULT false;
-- Signed-in users may read their own profile via the existing RLS policy.
GRANT SELECT ON public.profiles TO authenticated;
-- Narrow RPC: callers can change only their own email-discovery preference.
CREATE OR REPLACE FUNCTION public.cf_set_email_discovery(enabled boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 UPDATE public.profiles SET cf_email_discoverable = enabled WHERE id = auth.uid();
 IF NOT FOUND THEN RAISE EXCEPTION 'Profile not found'; END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.cf_set_email_discovery(boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cf_set_email_discovery(boolean) TO authenticated;
-- Postcard editing requires row ownership both before and after an update.
DROP POLICY IF EXISTS "cf postcards edit own" ON public.cf_postcards;
CREATE POLICY "cf postcards edit own" ON public.cf_postcards FOR UPDATE TO authenticated
USING (author_id=auth.uid()) WITH CHECK
(author_id=auth.uid() AND (visibility <> 'direct' OR app.cf_are_friends(auth.uid(),recipient_id)));
GRANT UPDATE (destination,message,visibility,recipient_id) ON public.cf_postcards TO authenticated;
COMMIT;
