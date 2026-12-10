-- Catching Flights V4.11: push notifications.
-- Remembers which phones said yes to notifications. Each person can only see and remove their own.
-- Your test branch and live site share one Supabase database, so this applies to both. Safe for the live app.
-- Safe to run more than once.
BEGIN;

CREATE TABLE IF NOT EXISTS public.cf_push_subscriptions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  endpoint text NOT NULL UNIQUE CHECK (endpoint ~ '^https://' AND char_length(endpoint) <= 1000),
  p256dh text NOT NULL CHECK (char_length(p256dh) BETWEEN 20 AND 200),
  auth text NOT NULL CHECK (char_length(auth) BETWEEN 8 AND 100),
  device text CHECK (device IS NULL OR char_length(device) <= 120),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS cf_push_subscriptions_user ON public.cf_push_subscriptions(user_id);
ALTER TABLE public.cf_push_subscriptions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.cf_push_subscriptions FROM anon, authenticated;
GRANT SELECT, DELETE ON public.cf_push_subscriptions TO authenticated;

DROP POLICY IF EXISTS "cf push read own" ON public.cf_push_subscriptions;
CREATE POLICY "cf push read own" ON public.cf_push_subscriptions FOR SELECT TO authenticated USING (user_id = auth.uid());
DROP POLICY IF EXISTS "cf push remove own" ON public.cf_push_subscriptions;
CREATE POLICY "cf push remove own" ON public.cf_push_subscriptions FOR DELETE TO authenticated USING (user_id = auth.uid());

-- Saving goes through this function so a phone that changes accounts moves to the person now signed in on it.
CREATE OR REPLACE FUNCTION public.cf_save_push_subscription(p_endpoint text, p_p256dh text, p_auth text, p_device text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in first'; END IF;
  DELETE FROM public.cf_push_subscriptions WHERE endpoint = p_endpoint;
  INSERT INTO public.cf_push_subscriptions(user_id, endpoint, p256dh, auth, device)
  VALUES (auth.uid(), p_endpoint, p_p256dh, p_auth, left(p_device, 120));
END $$;
REVOKE ALL ON FUNCTION public.cf_save_push_subscription(text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cf_save_push_subscription(text, text, text, text) TO authenticated;

COMMIT;
