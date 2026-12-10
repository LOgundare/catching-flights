-- Catching Flights V4.13: trip invite links and comment likes
-- Run after V4.12. Safe to run more than once. Test and live share this database; the live app keeps working after it runs.

BEGIN;

-- 1. Trip invite links -------------------------------------------------------
-- One link per group trip. Nobody can read this table directly: only the organizer gets the link, through cf_trip_link.
CREATE TABLE IF NOT EXISTS public.cf_trip_links (
  trip_id uuid PRIMARY KEY REFERENCES public.shared_trips(id) ON DELETE CASCADE,
  token text NOT NULL UNIQUE CHECK (token ~ '^[a-f0-9]{32}$'),
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.cf_trip_links ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.cf_trip_links FROM PUBLIC, anon, authenticated;

-- Organizer only: get the trip's link, making one if needed. p_new = true replaces it, so the old link stops working.
CREATE OR REPLACE FUNCTION public.cf_trip_link(p_trip uuid, p_new boolean DEFAULT false)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE tok text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.shared_trips WHERE id = p_trip AND owner = auth.uid()) THEN
    RAISE EXCEPTION 'Only the organizer can share an invite link';
  END IF;
  IF NOT p_new THEN SELECT token INTO tok FROM public.cf_trip_links WHERE trip_id = p_trip; END IF;
  IF tok IS NULL THEN
    tok := replace(gen_random_uuid()::text, '-', '');
    INSERT INTO public.cf_trip_links (trip_id, token) VALUES (p_trip, tok)
    ON CONFLICT (trip_id) DO UPDATE SET token = EXCLUDED.token, created_at = now();
  END IF;
  RETURN tok;
END $$;

CREATE OR REPLACE FUNCTION public.cf_trip_link_off(p_trip uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.shared_trips WHERE id = p_trip AND owner = auth.uid()) THEN
    RAISE EXCEPTION 'Only the organizer can turn off the invite link';
  END IF;
  DELETE FROM public.cf_trip_links WHERE trip_id = p_trip;
END $$;

-- What someone sees after opening a link and signing in. Only what an invite shows: name, place, dates, organizer.
CREATE OR REPLACE FUNCTION public.cf_trip_link_preview(p_token text)
RETURNS TABLE(trip_id uuid, title text, country text, start_date date, end_date date,
              organizer uuid, organizer_name text, organizer_avatar text, going integer, my_status text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT t.id, t.title, t.country, t.start_date, t.end_date,
         t.owner, coalesce(p.display_name, p.username), p.avatar_path,
         (SELECT count(*)::int FROM public.trip_members m WHERE m.trip_id = t.id AND m.status = 'going') + 1,
         CASE WHEN t.owner = auth.uid() THEN 'organizer'
              ELSE (SELECT m.status FROM public.trip_members m WHERE m.trip_id = t.id AND m.user_id = auth.uid()) END
  FROM public.cf_trip_links l
  JOIN public.shared_trips t ON t.id = l.trip_id
  LEFT JOIN public.profiles p ON p.id = t.owner
  WHERE auth.uid() IS NOT NULL AND p_token ~ '^[a-f0-9]{32}$' AND l.token = p_token;
$$;

-- Join (or update your answer) from a link. Returns the trip so the app can open it.
CREATE OR REPLACE FUNCTION public.cf_trip_link_join(p_token text, p_status text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE uid uuid := auth.uid(); t record;
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
  IF p_status NOT IN ('going', 'maybe') THEN RAISE EXCEPTION 'Choose Going or Maybe'; END IF;
  SELECT s.id, s.owner, s.start_date, s.plan INTO t
  FROM public.cf_trip_links l JOIN public.shared_trips s ON s.id = l.trip_id
  WHERE p_token ~ '^[a-f0-9]{32}$' AND l.token = p_token;
  IF NOT FOUND THEN RAISE EXCEPTION 'This invite link has been turned off. Ask the organizer for a new one.'; END IF;
  IF t.owner = uid THEN RETURN t.id; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = uid) THEN RAISE EXCEPTION 'Finish setting up your profile first'; END IF;
  IF nullif(t.plan->>'rsvp_deadline', '') IS NOT NULL AND (now() AT TIME ZONE 'America/Toronto')::date > (t.plan->>'rsvp_deadline')::date
     AND NOT EXISTS (SELECT 1 FROM public.trip_members WHERE trip_id = t.id AND user_id = uid) THEN
    RAISE EXCEPTION 'The RSVP date for this trip has passed. Ask the organizer to add you.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.trip_members WHERE trip_id = t.id AND user_id = uid)
     AND (SELECT count(*) FROM public.trip_members WHERE trip_id = t.id) >= 50 THEN
    RAISE EXCEPTION 'This trip is full (50 people)';
  END IF;
  INSERT INTO public.trip_members (trip_id, user_id, status) VALUES (t.id, uid, p_status)
  ON CONFLICT (trip_id, user_id) DO UPDATE SET status = EXCLUDED.status;
  RETURN t.id;
END $$;

REVOKE EXECUTE ON FUNCTION public.cf_trip_link(uuid, boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.cf_trip_link_off(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.cf_trip_link_preview(text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.cf_trip_link_join(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cf_trip_link(uuid, boolean), public.cf_trip_link_off(uuid),
  public.cf_trip_link_preview(text), public.cf_trip_link_join(text, text) TO authenticated;

-- Someone joining from a link tells the organizer ("Dee joined Kyoto from your link") instead of inviting themselves.
CREATE OR REPLACE FUNCTION public.cf_on_trip_member()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE t record;
BEGIN
  SELECT id, owner, title INTO t FROM public.shared_trips WHERE id = NEW.trip_id;
  IF NOT FOUND THEN RETURN NEW; END IF;
  IF TG_OP = 'INSERT' AND NEW.status = 'invited' THEN
    PERFORM public.cf_notify(NEW.user_id, t.owner, 'trip_invite', t.id, jsonb_build_object('title', t.title));
  ELSIF TG_OP = 'INSERT' THEN
    PERFORM public.cf_notify(t.owner, NEW.user_id, 'trip_rsvp', t.id, jsonb_build_object('title', t.title, 'status', NEW.status, 'joined', true));
  ELSIF NEW.status IS DISTINCT FROM OLD.status AND NEW.status IN ('going','declined','maybe') THEN
    PERFORM public.cf_notify(t.owner, NEW.user_id, 'trip_rsvp', t.id, jsonb_build_object('title', t.title, 'status', NEW.status));
  END IF;
  RETURN NEW;
END $$;
REVOKE EXECUTE ON FUNCTION public.cf_on_trip_member() FROM PUBLIC, anon, authenticated;

-- 2. Likes on comments -------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.cf_comment_likes (
  comment_id uuid NOT NULL REFERENCES public.cf_postcard_comments(id) ON DELETE CASCADE,
  user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (comment_id, user_id)
);
CREATE TABLE IF NOT EXISTS public.trip_comment_likes (
  comment_id uuid NOT NULL REFERENCES public.trip_comments(id) ON DELETE CASCADE,
  user_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (comment_id, user_id)
);
CREATE INDEX IF NOT EXISTS cf_comment_likes_user ON public.cf_comment_likes(user_id);
CREATE INDEX IF NOT EXISTS trip_comment_likes_user ON public.trip_comment_likes(user_id);
ALTER TABLE public.cf_comment_likes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.trip_comment_likes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.cf_comment_likes, public.trip_comment_likes FROM PUBLIC, anon, authenticated;
GRANT SELECT, DELETE ON public.cf_comment_likes, public.trip_comment_likes TO authenticated;
GRANT INSERT (comment_id) ON public.cf_comment_likes, public.trip_comment_likes TO authenticated;

-- You can see and like a comment's likes when you can see the comment itself.
DROP POLICY IF EXISTS "cf comment likes read" ON public.cf_comment_likes;
DROP POLICY IF EXISTS "cf comment likes add" ON public.cf_comment_likes;
DROP POLICY IF EXISTS "cf comment likes remove" ON public.cf_comment_likes;
CREATE POLICY "cf comment likes read" ON public.cf_comment_likes FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.cf_postcard_comments c WHERE c.id = comment_id));
CREATE POLICY "cf comment likes add" ON public.cf_comment_likes FOR INSERT TO authenticated
  WITH CHECK (user_id = (SELECT auth.uid()) AND EXISTS (SELECT 1 FROM public.cf_postcard_comments c WHERE c.id = comment_id));
CREATE POLICY "cf comment likes remove" ON public.cf_comment_likes FOR DELETE TO authenticated
  USING (user_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS "trip comment likes read" ON public.trip_comment_likes;
DROP POLICY IF EXISTS "trip comment likes add" ON public.trip_comment_likes;
DROP POLICY IF EXISTS "trip comment likes remove" ON public.trip_comment_likes;
CREATE POLICY "trip comment likes read" ON public.trip_comment_likes FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.trip_comments c WHERE c.id = comment_id));
CREATE POLICY "trip comment likes add" ON public.trip_comment_likes FOR INSERT TO authenticated
  WITH CHECK (user_id = (SELECT auth.uid()) AND EXISTS (SELECT 1 FROM public.trip_comments c WHERE c.id = comment_id));
CREATE POLICY "trip comment likes remove" ON public.trip_comment_likes FOR DELETE TO authenticated
  USING (user_id = (SELECT auth.uid()));

-- New notification type. Comment likes show in the app only (the push sender skips them).
ALTER TABLE public.cf_notifications DROP CONSTRAINT IF EXISTS cf_notifications_kind_check;
ALTER TABLE public.cf_notifications ADD CONSTRAINT cf_notifications_kind_check CHECK (kind = ANY (ARRAY[
  'postcard_like','postcard_comment','postcard_direct','friend_request','friend_accepted','trip_invite','trip_rsvp',
  'goal_invite','goal_milestone','trip_comment','trip_plan','friend_review','comment_reply','comment_like']));

-- Liking, unliking and liking again shouldn't stack up notifications.
CREATE OR REPLACE FUNCTION public.cf_notify(p_user uuid, p_actor uuid, p_kind text, p_ref uuid, p_data jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF p_user IS NULL OR p_user = p_actor THEN RETURN; END IF;
  IF EXISTS (SELECT 1 FROM public.cf_notifications n WHERE n.user_id = p_user AND n.kind = p_kind
             AND n.ref_id IS NOT DISTINCT FROM p_ref AND n.actor_id IS NOT DISTINCT FROM p_actor
             AND n.read_at IS NULL AND n.kind IN ('postcard_like','friend_request','trip_invite','goal_invite','trip_plan','comment_like')) THEN RETURN; END IF;
  INSERT INTO public.cf_notifications (user_id, actor_id, kind, ref_id, data) VALUES (p_user, p_actor, p_kind, p_ref, coalesce(p_data, '{}'::jsonb));
  DELETE FROM public.cf_notifications WHERE user_id = p_user AND created_at < now() - interval '90 days';
END $$;

CREATE OR REPLACE FUNCTION public.cf_on_comment_like()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE c record;
BEGIN
  IF TG_TABLE_NAME = 'cf_comment_likes' THEN
    SELECT k.author_id, k.body, p.id AS ref, p.destination INTO c
    FROM public.cf_postcard_comments k JOIN public.cf_postcards p ON p.id = k.postcard_id WHERE k.id = NEW.comment_id;
    IF FOUND THEN PERFORM public.cf_notify(c.author_id, NEW.user_id, 'comment_like', c.ref,
      jsonb_build_object('on', 'postcard', 'destination', c.destination, 'snippet', left(c.body, 80))); END IF;
  ELSE
    SELECT k.author_id, k.body, s.id AS ref, s.title INTO c
    FROM public.trip_comments k JOIN public.shared_trips s ON s.id = k.trip_id WHERE k.id = NEW.comment_id;
    IF FOUND THEN PERFORM public.cf_notify(c.author_id, NEW.user_id, 'comment_like', c.ref,
      jsonb_build_object('on', 'trip', 'title', c.title, 'snippet', left(c.body, 80))); END IF;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS cf_notify_comment_like ON public.cf_comment_likes;
CREATE TRIGGER cf_notify_comment_like AFTER INSERT ON public.cf_comment_likes FOR EACH ROW EXECUTE FUNCTION public.cf_on_comment_like();
DROP TRIGGER IF EXISTS cf_notify_trip_comment_like ON public.trip_comment_likes;
CREATE TRIGGER cf_notify_trip_comment_like AFTER INSERT ON public.trip_comment_likes FOR EACH ROW EXECUTE FUNCTION public.cf_on_comment_like();
REVOKE EXECUTE ON FUNCTION public.cf_on_comment_like() FROM PUBLIC, anon, authenticated;

COMMIT;
NOTIFY pgrst, 'reload schema';
