-- Catching Flights V4.5: in-app notifications.
-- Run once in Supabase > SQL Editor. Safe to run more than once.
-- Notifications are created by the database itself (triggers), so nobody can send fake ones from the app,
-- and each person can only read, mark read or clear their own.

CREATE TABLE IF NOT EXISTS public.cf_notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  actor_id uuid REFERENCES auth.users(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('postcard_like','postcard_comment','postcard_direct','friend_request','friend_accepted','trip_invite','trip_rsvp','goal_invite','goal_milestone')),
  ref_id uuid,
  data jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  read_at timestamptz
);
CREATE INDEX IF NOT EXISTS cf_notifications_user_created ON public.cf_notifications (user_id, created_at DESC);
ALTER TABLE public.cf_notifications ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.cf_notifications FROM anon, authenticated;
GRANT SELECT, DELETE ON public.cf_notifications TO authenticated;
GRANT UPDATE (read_at) ON public.cf_notifications TO authenticated;
DROP POLICY IF EXISTS "cf notifications read own" ON public.cf_notifications;
CREATE POLICY "cf notifications read own" ON public.cf_notifications FOR SELECT TO authenticated USING (user_id = auth.uid());
DROP POLICY IF EXISTS "cf notifications mark own" ON public.cf_notifications;
CREATE POLICY "cf notifications mark own" ON public.cf_notifications FOR UPDATE TO authenticated USING (user_id = auth.uid()) WITH CHECK (user_id = auth.uid());
DROP POLICY IF EXISTS "cf notifications clear own" ON public.cf_notifications;
CREATE POLICY "cf notifications clear own" ON public.cf_notifications FOR DELETE TO authenticated USING (user_id = auth.uid());

-- One place that writes notifications. Skips notifying yourself, collapses repeats of the same unread
-- notification, and keeps each inbox to the last 90 days.
CREATE OR REPLACE FUNCTION public.cf_notify(p_user uuid, p_actor uuid, p_kind text, p_ref uuid, p_data jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF p_user IS NULL OR p_user = p_actor THEN RETURN; END IF;
  IF EXISTS (SELECT 1 FROM public.cf_notifications n WHERE n.user_id = p_user AND n.kind = p_kind
             AND n.ref_id IS NOT DISTINCT FROM p_ref AND n.actor_id IS NOT DISTINCT FROM p_actor
             AND n.read_at IS NULL AND n.kind IN ('postcard_like','friend_request','trip_invite','goal_invite')) THEN RETURN; END IF;
  INSERT INTO public.cf_notifications (user_id, actor_id, kind, ref_id, data) VALUES (p_user, p_actor, p_kind, p_ref, coalesce(p_data, '{}'::jsonb));
  DELETE FROM public.cf_notifications WHERE user_id = p_user AND created_at < now() - interval '90 days';
END $$;
REVOKE ALL ON FUNCTION public.cf_notify(uuid, uuid, text, uuid, jsonb) FROM PUBLIC, anon, authenticated;

-- Likes
CREATE OR REPLACE FUNCTION public.cf_on_like() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE pc record;
BEGIN
  SELECT id, author_id, destination INTO pc FROM public.cf_postcards WHERE id = NEW.postcard_id;
  IF FOUND THEN PERFORM public.cf_notify(pc.author_id, NEW.user_id, 'postcard_like', pc.id, jsonb_build_object('destination', pc.destination)); END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS cf_notify_like ON public.cf_postcard_likes;
CREATE TRIGGER cf_notify_like AFTER INSERT ON public.cf_postcard_likes FOR EACH ROW EXECUTE FUNCTION public.cf_on_like();

-- Comments
CREATE OR REPLACE FUNCTION public.cf_on_comment() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE pc record;
BEGIN
  SELECT id, author_id, destination INTO pc FROM public.cf_postcards WHERE id = NEW.postcard_id;
  IF FOUND THEN PERFORM public.cf_notify(pc.author_id, NEW.author_id, 'postcard_comment', pc.id, jsonb_build_object('destination', pc.destination, 'snippet', left(NEW.body, 80))); END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS cf_notify_comment ON public.cf_postcard_comments;
CREATE TRIGGER cf_notify_comment AFTER INSERT ON public.cf_postcard_comments FOR EACH ROW EXECUTE FUNCTION public.cf_on_comment();

-- Postcards sent straight to someone
CREATE OR REPLACE FUNCTION public.cf_on_postcard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NEW.visibility = 'direct' AND NEW.recipient_id IS NOT NULL THEN
    PERFORM public.cf_notify(NEW.recipient_id, NEW.author_id, 'postcard_direct', NEW.id, jsonb_build_object('destination', NEW.destination));
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS cf_notify_postcard ON public.cf_postcards;
CREATE TRIGGER cf_notify_postcard AFTER INSERT ON public.cf_postcards FOR EACH ROW EXECUTE FUNCTION public.cf_on_postcard();

-- Friend requests and acceptances
CREATE OR REPLACE FUNCTION public.cf_on_friendship() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF TG_OP = 'INSERT' AND NEW.status = 'pending' THEN
    PERFORM public.cf_notify(NEW.addressee, NEW.requester, 'friend_request', NULL, '{}'::jsonb);
  ELSIF TG_OP = 'UPDATE' AND OLD.status = 'pending' AND NEW.status = 'accepted' THEN
    PERFORM public.cf_notify(NEW.requester, NEW.addressee, 'friend_accepted', NULL, '{}'::jsonb);
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS cf_notify_friendship ON public.friendships;
CREATE TRIGGER cf_notify_friendship AFTER INSERT OR UPDATE OF status ON public.friendships FOR EACH ROW EXECUTE FUNCTION public.cf_on_friendship();

-- Group trip invites and replies
CREATE OR REPLACE FUNCTION public.cf_on_trip_member() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE t record;
BEGIN
  SELECT id, owner, title INTO t FROM public.shared_trips WHERE id = NEW.trip_id;
  IF NOT FOUND THEN RETURN NEW; END IF;
  IF TG_OP = 'INSERT' THEN
    PERFORM public.cf_notify(NEW.user_id, t.owner, 'trip_invite', t.id, jsonb_build_object('title', t.title));
  ELSIF NEW.status IS DISTINCT FROM OLD.status AND NEW.status IN ('going','declined') THEN
    PERFORM public.cf_notify(t.owner, NEW.user_id, 'trip_rsvp', t.id, jsonb_build_object('title', t.title, 'status', NEW.status));
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS cf_notify_trip_member ON public.trip_members;
CREATE TRIGGER cf_notify_trip_member AFTER INSERT OR UPDATE OF status ON public.trip_members FOR EACH ROW EXECUTE FUNCTION public.cf_on_trip_member();

-- Shared savings: invites, and everyone in the goal hears when the total passes 50%, 75%, 90% and 100%
CREATE OR REPLACE FUNCTION public.cf_on_goal_member() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE g record; total_after numeric; total_before numeric; step int; m record;
BEGIN
  SELECT id, owner, name, target INTO g FROM public.goals WHERE id = NEW.goal_id;
  IF NOT FOUND THEN RETURN NEW; END IF;
  IF TG_OP = 'INSERT' THEN
    PERFORM public.cf_notify(NEW.user_id, g.owner, 'goal_invite', g.id, jsonb_build_object('name', g.name));
    RETURN NEW;
  END IF;
  IF coalesce(g.target, 0) <= 0 OR NEW.saved IS NOT DISTINCT FROM OLD.saved THEN RETURN NEW; END IF;
  SELECT coalesce(sum(saved), 0) INTO total_after FROM public.goal_members WHERE goal_id = g.id;
  total_before := total_after - coalesce(NEW.saved, 0) + coalesce(OLD.saved, 0);
  FOREACH step IN ARRAY ARRAY[100, 90, 75, 50] LOOP
    IF total_after * 100 >= g.target * step AND total_before * 100 < g.target * step THEN
      FOR m IN SELECT user_id FROM public.goal_members WHERE goal_id = g.id LOOP
        INSERT INTO public.cf_notifications (user_id, actor_id, kind, ref_id, data)
        VALUES (m.user_id, NEW.user_id, 'goal_milestone', g.id, jsonb_build_object('name', g.name, 'pct', step, 'total', total_after, 'target', g.target));
      END LOOP;
      EXIT;
    END IF;
  END LOOP;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS cf_notify_goal_member ON public.goal_members;
CREATE TRIGGER cf_notify_goal_member AFTER INSERT OR UPDATE OF saved ON public.goal_members FOR EACH ROW EXECUTE FUNCTION public.cf_on_goal_member();

REVOKE ALL ON FUNCTION public.cf_on_like(), public.cf_on_comment(), public.cf_on_postcard(), public.cf_on_friendship(), public.cf_on_trip_member(), public.cf_on_goal_member() FROM PUBLIC, anon, authenticated;
