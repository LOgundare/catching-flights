-- V4.10.3: Reviews are visible to the author and accepted friends only.
-- Run AFTER V4.10.2_REVIEW_PRIVACY.sql, if it was previously applied.
-- This removes the review sharing choices, NOT postcard privacy settings.
BEGIN;
DROP POLICY IF EXISTS "cf reviews read" ON public.cf_reviews;
CREATE POLICY "cf reviews read" ON public.cf_reviews
  FOR SELECT TO authenticated
  USING (author_id = auth.uid() OR app.cf_are_friends(author_id, auth.uid()));
-- Legacy review-sharing settings are no longer consulted. Preserve the table
-- for a future opt-in privacy feature rather than dropping user data.
-- Restore review notification behavior independent of legacy settings.
CREATE OR REPLACE FUNCTION public.cf_on_review() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE r record;
BEGIN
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
