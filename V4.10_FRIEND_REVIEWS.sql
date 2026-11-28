-- Catching Flights V4.10: friend reviews.
-- A review is a memory you chose to share. Only you and your friends can read it.
-- Your test branch and live site share one Supabase database, so this applies to both. Safe for the live app.
-- Safe to run more than once.
BEGIN;

CREATE TABLE IF NOT EXISTS public.cf_reviews (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  author_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  source_id text NOT NULL CHECK (char_length(source_id) BETWEEN 1 AND 80),
  country text NOT NULL CHECK (char_length(country) BETWEEN 1 AND 80),
  place text CHECK (place IS NULL OR char_length(place) <= 80),
  visited_on date,
  rating int CHECK (rating IS NULL OR rating BETWEEN 1 AND 5),
  note text CHECK (note IS NULL OR char_length(note) <= 600),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (author_id, source_id)
);
CREATE INDEX IF NOT EXISTS cf_reviews_author ON public.cf_reviews(author_id, created_at DESC);
ALTER TABLE public.cf_reviews ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.cf_reviews FROM anon, authenticated;
GRANT SELECT, DELETE ON public.cf_reviews TO authenticated;
GRANT INSERT (author_id, source_id, country, place, visited_on, rating, note, updated_at) ON public.cf_reviews TO authenticated;
-- Saving a review sends the whole row, so author_id and source_id are included. The policies below still lock every row to its author.
GRANT UPDATE (author_id, source_id, country, place, visited_on, rating, note, updated_at) ON public.cf_reviews TO authenticated;

DROP POLICY IF EXISTS "cf reviews read" ON public.cf_reviews;
CREATE POLICY "cf reviews read" ON public.cf_reviews FOR SELECT TO authenticated
USING (author_id = auth.uid() OR app.cf_are_friends(author_id, auth.uid()));
DROP POLICY IF EXISTS "cf reviews add" ON public.cf_reviews;
CREATE POLICY "cf reviews add" ON public.cf_reviews FOR INSERT TO authenticated
WITH CHECK (author_id = auth.uid());
DROP POLICY IF EXISTS "cf reviews edit" ON public.cf_reviews;
CREATE POLICY "cf reviews edit" ON public.cf_reviews FOR UPDATE TO authenticated
USING (author_id = auth.uid()) WITH CHECK (author_id = auth.uid());
DROP POLICY IF EXISTS "cf reviews remove" ON public.cf_reviews;
CREATE POLICY "cf reviews remove" ON public.cf_reviews FOR DELETE TO authenticated
USING (author_id = auth.uid());

-- New notification kind.
ALTER TABLE public.cf_notifications DROP CONSTRAINT IF EXISTS cf_notifications_kind_check;
ALTER TABLE public.cf_notifications ADD CONSTRAINT cf_notifications_kind_check CHECK (kind IN ('postcard_like','postcard_comment','postcard_direct','friend_request','friend_accepted','trip_invite','trip_rsvp','goal_invite','goal_milestone','trip_comment','trip_plan','friend_review'));

-- When a review is first shared, tell friends who have that country saved as a dream (not as visited).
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
DROP TRIGGER IF EXISTS cf_reviews_notify ON public.cf_reviews;
CREATE TRIGGER cf_reviews_notify AFTER INSERT ON public.cf_reviews FOR EACH ROW EXECUTE FUNCTION public.cf_on_review();

COMMIT;
