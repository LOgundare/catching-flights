-- Catching Flights V4.10.2: server-enforced review privacy.
-- Default 'all' means ALL ACCEPTED FRIENDS, not anonymous internet users.
-- Run after V4.10_FRIEND_REVIEWS.sql. Existing reviews remain friend-visible by default.
BEGIN;
CREATE TABLE IF NOT EXISTS public.cf_review_settings (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  mode text NOT NULL DEFAULT 'all' CHECK (mode IN ('all','pick','none')),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.cf_review_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.cf_review_settings FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE (mode, updated_at) ON public.cf_review_settings TO authenticated;
DROP POLICY IF EXISTS "cf review settings own read" ON public.cf_review_settings;
CREATE POLICY "cf review settings own read" ON public.cf_review_settings FOR SELECT TO authenticated USING (user_id = auth.uid());
DROP POLICY IF EXISTS "cf review settings own insert" ON public.cf_review_settings;
CREATE POLICY "cf review settings own insert" ON public.cf_review_settings FOR INSERT TO authenticated WITH CHECK (user_id = auth.uid());
DROP POLICY IF EXISTS "cf review settings own update" ON public.cf_review_settings;
CREATE POLICY "cf review settings own update" ON public.cf_review_settings FOR UPDATE TO authenticated USING (user_id = auth.uid()) WITH CHECK (user_id = auth.uid());

-- Mark legacy published rows shared once; never reset user choices on rerun.
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='cf_reviews' AND column_name='shared') THEN
    ALTER TABLE public.cf_reviews ADD COLUMN shared boolean NOT NULL DEFAULT true;
  END IF;
END $$;
-- A future row's shared flag only matters in 'pick' mode; 'all' remains default.
GRANT INSERT (shared) ON public.cf_reviews TO authenticated;
GRANT UPDATE (shared) ON public.cf_reviews TO authenticated;

-- SECURITY DEFINER avoids settings-table RLS hiding the author's mode from friends.
CREATE OR REPLACE FUNCTION public.cf_can_read_review(p_author uuid, p_shared boolean)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT p_author = auth.uid()
    OR (app.cf_are_friends(p_author, auth.uid())
      AND CASE (SELECT s.mode FROM public.cf_review_settings s WHERE s.user_id = p_author)
        WHEN 'none' THEN false WHEN 'pick' THEN p_shared ELSE true END);
$$;
REVOKE ALL ON FUNCTION public.cf_can_read_review(uuid,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.cf_can_read_review(uuid,boolean) TO authenticated;
-- SELECT RLS is authoritative even when the browser has stale preferences.
DROP POLICY IF EXISTS "cf reviews read" ON public.cf_reviews;
CREATE POLICY "cf reviews read" ON public.cf_reviews FOR SELECT TO authenticated
USING (public.cf_can_read_review(author_id, shared));
-- Do not notify friends about reviews when the author's sharing mode is 'none',
-- or when a selected-only review was not selected.
CREATE OR REPLACE FUNCTION public.cf_on_review() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r record; m text;
BEGIN
  SELECT mode INTO m FROM public.cf_review_settings WHERE user_id = NEW.author_id;
  IF m = 'none' OR (m = 'pick' AND NOT NEW.shared) THEN RETURN NEW; END IF;
  FOR r IN
    SELECT DISTINCT d.user_id FROM public.private_docs d
    WHERE d.kind = 'place'
      AND d.user_id <> NEW.author_id
      AND lower(trim(d.data->>'country')) = lower(trim(NEW.country))
      AND coalesce(d.data->>'status', 'dream') <> 'visited'
      AND app.cf_are_friends(d.user_id, NEW.author_id)
  LOOP
    PERFORM public.cf_notify(r.user_id, NEW.author_id, 'friend_review', NEW.id,
      jsonb_build_object('country', NEW.country, 'place', NEW.place, 'rating', NEW.rating));
  END LOOP;
  RETURN NEW;
END $$;
COMMIT;
