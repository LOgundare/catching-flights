-- Catching Flights V4.7: collaborative group trips.
-- Run once in Supabase > SQL Editor, after V4.5_NOTIFICATIONS.sql. Safe to run more than once.
-- Adds: a shared plan everyone on the trip can add to (or read-only, if the organizer chooses),
-- trip comments, saving together from a trip, and notifications for both.

-- 1. Organizer chooses: everyone can edit the plan (default) or only the organizer can.
ALTER TABLE public.shared_trips ADD COLUMN IF NOT EXISTS editable boolean NOT NULL DEFAULT true;
GRANT UPDATE (editable) ON public.shared_trips TO authenticated;

-- Who may change the plan: the organizer, or anyone on the trip who hasn't said "can't make it" when it's collaborative.
CREATE OR REPLACE FUNCTION app.can_edit_trip(t uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.shared_trips s WHERE s.id = t AND s.owner = auth.uid())
      OR EXISTS (SELECT 1 FROM public.shared_trips s JOIN public.trip_members m ON m.trip_id = s.id
                 WHERE s.id = t AND s.editable AND m.user_id = auth.uid() AND m.status <> 'declined');
$$;
REVOKE ALL ON FUNCTION app.can_edit_trip(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION app.can_edit_trip(uuid) TO authenticated;

-- 2. The shared plan: one row per stop or idea. day_no 0 = "Ideas" (no day yet).
CREATE TABLE IF NOT EXISTS public.trip_plan_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  trip_id uuid NOT NULL REFERENCES public.shared_trips(id) ON DELETE CASCADE,
  day_no int NOT NULL DEFAULT 0 CHECK (day_no BETWEEN 0 AND 60),
  time text CHECK (time IS NULL OR char_length(time) <= 20),
  text text NOT NULL CHECK (char_length(btrim(text)) BETWEEN 1 AND 200),
  position int NOT NULL DEFAULT 0,
  author_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS trip_plan_items_trip ON public.trip_plan_items (trip_id, day_no, position);
ALTER TABLE public.trip_plan_items ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.trip_plan_items FROM anon, authenticated;
GRANT SELECT, DELETE ON public.trip_plan_items TO authenticated;
GRANT INSERT (trip_id, day_no, time, text, position) ON public.trip_plan_items TO authenticated;
GRANT UPDATE (day_no, time, text, position) ON public.trip_plan_items TO authenticated;
DROP POLICY IF EXISTS "trip plan read" ON public.trip_plan_items;
CREATE POLICY "trip plan read" ON public.trip_plan_items FOR SELECT TO authenticated USING (app.can_see_trip(trip_id));
DROP POLICY IF EXISTS "trip plan add" ON public.trip_plan_items;
CREATE POLICY "trip plan add" ON public.trip_plan_items FOR INSERT TO authenticated WITH CHECK (author_id = auth.uid() AND app.can_edit_trip(trip_id));
DROP POLICY IF EXISTS "trip plan edit" ON public.trip_plan_items;
CREATE POLICY "trip plan edit" ON public.trip_plan_items FOR UPDATE TO authenticated USING (app.can_edit_trip(trip_id)) WITH CHECK (app.can_edit_trip(trip_id));
DROP POLICY IF EXISTS "trip plan remove" ON public.trip_plan_items;
CREATE POLICY "trip plan remove" ON public.trip_plan_items FOR DELETE TO authenticated USING (app.can_edit_trip(trip_id));

-- Move plans saved the old way (inside the trip) into the shared plan, once.
INSERT INTO public.trip_plan_items (trip_id, day_no, time, text, position, author_id)
SELECT s.id, LEAST(d.ord, 60)::int, NULLIF(st.value->>'time', ''), left(btrim(st.value->>'text'), 200), st.ord::int, s.owner
FROM public.shared_trips s
CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(s.plan->'days') = 'array' THEN s.plan->'days' ELSE '[]'::jsonb END) WITH ORDINALITY AS d(value, ord)
CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(d.value->'stops') = 'array' THEN d.value->'stops' ELSE '[]'::jsonb END) WITH ORDINALITY AS st(value, ord)
WHERE coalesce(btrim(st.value->>'text'), '') <> ''
  AND NOT EXISTS (SELECT 1 FROM public.trip_plan_items i WHERE i.trip_id = s.id);

-- 3. Trip comments (for ideas, questions, and suggestions when the plan is read-only).
CREATE TABLE IF NOT EXISTS public.trip_comments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  trip_id uuid NOT NULL REFERENCES public.shared_trips(id) ON DELETE CASCADE,
  author_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  body text NOT NULL CHECK (char_length(btrim(body)) BETWEEN 1 AND 500),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS trip_comments_trip ON public.trip_comments (trip_id, created_at);
ALTER TABLE public.trip_comments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.trip_comments FROM anon, authenticated;
GRANT SELECT, DELETE ON public.trip_comments TO authenticated;
GRANT INSERT (trip_id, body) ON public.trip_comments TO authenticated;
DROP POLICY IF EXISTS "trip comments read" ON public.trip_comments;
CREATE POLICY "trip comments read" ON public.trip_comments FOR SELECT TO authenticated USING (app.can_see_trip(trip_id));
DROP POLICY IF EXISTS "trip comments add" ON public.trip_comments;
CREATE POLICY "trip comments add" ON public.trip_comments FOR INSERT TO authenticated WITH CHECK (author_id = auth.uid() AND app.can_see_trip(trip_id));
DROP POLICY IF EXISTS "trip comments remove" ON public.trip_comments;
CREATE POLICY "trip comments remove" ON public.trip_comments FOR DELETE TO authenticated USING (author_id = auth.uid() OR app.owns_trip(trip_id));

-- 4. Saving together from a trip: whoever starts it, everyone on the trip (except people who can't make it) is added.
CREATE OR REPLACE FUNCTION public.cf_start_trip_savings(p_trip uuid, p_name text, p_target numeric, p_by date)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE t record; gid uuid; me uuid := auth.uid(); nm text := left(btrim(coalesce(p_name, '')), 60);
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
  SELECT id, owner, title INTO t FROM public.shared_trips WHERE id = p_trip;
  IF NOT FOUND THEN RAISE EXCEPTION 'Trip not found'; END IF;
  IF t.owner <> me AND NOT EXISTS (SELECT 1 FROM public.trip_members WHERE trip_id = p_trip AND user_id = me AND status <> 'declined') THEN
    RAISE EXCEPTION 'Only people on this trip can start saving for it';
  END IF;
  IF nm = '' THEN nm := left(t.title || ' fund', 60); END IF;
  IF p_target IS NOT NULL AND p_target < 0 THEN RAISE EXCEPTION 'Target must be 0 or more'; END IF;
  INSERT INTO public.goals (owner, name, target, by_date, trip_id) VALUES (me, nm, p_target, p_by, p_trip) RETURNING id INTO gid;
  INSERT INTO public.goal_members (goal_id, user_id)
  SELECT gid, u FROM (SELECT t.owner AS u UNION SELECT user_id FROM public.trip_members WHERE trip_id = p_trip AND status <> 'declined') x
  ON CONFLICT DO NOTHING;
  RETURN gid;
END $$;
REVOKE ALL ON FUNCTION public.cf_start_trip_savings(uuid, text, numeric, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cf_start_trip_savings(uuid, text, numeric, date) TO authenticated;

-- 5. Notifications for trip comments and plan additions.
ALTER TABLE public.cf_notifications DROP CONSTRAINT IF EXISTS cf_notifications_kind_check;
ALTER TABLE public.cf_notifications ADD CONSTRAINT cf_notifications_kind_check CHECK (kind IN ('postcard_like','postcard_comment','postcard_direct','friend_request','friend_accepted','trip_invite','trip_rsvp','goal_invite','goal_milestone','trip_comment','trip_plan'));
CREATE OR REPLACE FUNCTION public.cf_notify(p_user uuid, p_actor uuid, p_kind text, p_ref uuid, p_data jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF p_user IS NULL OR p_user = p_actor THEN RETURN; END IF;
  IF EXISTS (SELECT 1 FROM public.cf_notifications n WHERE n.user_id = p_user AND n.kind = p_kind
             AND n.ref_id IS NOT DISTINCT FROM p_ref AND n.actor_id IS NOT DISTINCT FROM p_actor
             AND n.read_at IS NULL AND n.kind IN ('postcard_like','friend_request','trip_invite','goal_invite','trip_plan')) THEN RETURN; END IF;
  INSERT INTO public.cf_notifications (user_id, actor_id, kind, ref_id, data) VALUES (p_user, p_actor, p_kind, p_ref, coalesce(p_data, '{}'::jsonb));
  DELETE FROM public.cf_notifications WHERE user_id = p_user AND created_at < now() - interval '90 days';
END $$;
REVOKE ALL ON FUNCTION public.cf_notify(uuid, uuid, text, uuid, jsonb) FROM PUBLIC, anon, authenticated;

-- A comment from someone on the trip tells the organizer; a comment from the organizer tells everyone going or invited.
CREATE OR REPLACE FUNCTION public.cf_on_trip_comment() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE t record; m record;
BEGIN
  SELECT id, owner, title INTO t FROM public.shared_trips WHERE id = NEW.trip_id;
  IF NOT FOUND THEN RETURN NEW; END IF;
  IF NEW.author_id <> t.owner THEN
    PERFORM public.cf_notify(t.owner, NEW.author_id, 'trip_comment', t.id, jsonb_build_object('title', t.title, 'snippet', left(NEW.body, 80)));
  ELSE
    FOR m IN SELECT user_id FROM public.trip_members WHERE trip_id = t.id AND status <> 'declined' LOOP
      PERFORM public.cf_notify(m.user_id, NEW.author_id, 'trip_comment', t.id, jsonb_build_object('title', t.title, 'snippet', left(NEW.body, 80)));
    END LOOP;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS cf_notify_trip_comment ON public.trip_comments;
CREATE TRIGGER cf_notify_trip_comment AFTER INSERT ON public.trip_comments FOR EACH ROW EXECUTE FUNCTION public.cf_on_trip_comment();

-- Someone else adding to the plan tells the organizer (one notification until they look).
CREATE OR REPLACE FUNCTION public.cf_on_trip_plan() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE t record;
BEGIN
  SELECT id, owner, title INTO t FROM public.shared_trips WHERE id = NEW.trip_id;
  IF FOUND THEN PERFORM public.cf_notify(t.owner, NEW.author_id, 'trip_plan', t.id, jsonb_build_object('title', t.title, 'snippet', left(NEW.text, 80))); END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS cf_notify_trip_plan ON public.trip_plan_items;
CREATE TRIGGER cf_notify_trip_plan AFTER INSERT ON public.trip_plan_items FOR EACH ROW EXECUTE FUNCTION public.cf_on_trip_plan();
REVOKE ALL ON FUNCTION public.cf_on_trip_comment(), public.cf_on_trip_plan() FROM PUBLIC, anon, authenticated;
