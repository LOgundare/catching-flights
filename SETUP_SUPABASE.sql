-- Catching Flights V4.1: reviewed, repeatable setup.
-- Run in Supabase SQL Editor as project administrator; do not deploy frontend until verified.
-- Existing V4 tables are preserved. All new social content is access-controlled by RLS.

-- An accepted friendship is the only relationship that grants private social access.
CREATE OR REPLACE FUNCTION app.cf_are_friends(a uuid, b uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
 SELECT a IS NOT NULL AND b IS NOT NULL AND EXISTS (
   SELECT 1 FROM public.friendships f WHERE f.status='accepted'
     AND ((f.requester=a AND f.addressee=b) OR (f.requester=b AND f.addressee=a))
 );
$$;
REVOKE ALL ON FUNCTION app.cf_are_friends(uuid,uuid) FROM PUBLIC, anon;
GRANT USAGE ON SCHEMA app TO authenticated;
GRANT EXECUTE ON FUNCTION app.cf_are_friends(uuid,uuid) TO authenticated;

-- Prevent changing participants or backdating accepted friendships.
-- Existing protection trigger remains installed; it only permits pending -> accepted by recipient.
-- Prevent profile access from pending requests (older helper treated pending as connected).
CREATE OR REPLACE FUNCTION app.can_see_profile(who uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
 SELECT auth.uid()=who OR app.cf_are_friends(auth.uid(),who)
 OR EXISTS (SELECT 1 FROM public.shared_trips t
   WHERE (t.owner=auth.uid() OR EXISTS(SELECT 1 FROM public.trip_members m WHERE m.trip_id=t.id AND m.user_id=auth.uid()))
   AND (t.owner=who OR EXISTS(SELECT 1 FROM public.trip_members m WHERE m.trip_id=t.id AND m.user_id=who)))
 OR EXISTS (SELECT 1 FROM public.goals g
   WHERE (g.owner=auth.uid() OR EXISTS(SELECT 1 FROM public.goal_members m WHERE m.goal_id=g.id AND m.user_id=auth.uid()))
   AND (g.owner=who OR EXISTS(SELECT 1 FROM public.goal_members m WHERE m.goal_id=g.id AND m.user_id=who)));
$$;

-- Username discovery is enabled. Email discovery is opt-in and exact-match only.
-- Existing profiles default to NOT discoverable by email.
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS cf_email_discoverable boolean NOT NULL DEFAULT false;

-- Discovery returns only basic profile fields; never an email address.
-- auth.users is queried inside a restricted SECURITY DEFINER function, never exposed as a table.
CREATE OR REPLACE FUNCTION public.cf_find_traveler(query text)
RETURNS TABLE(id uuid, username text, display_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
 SELECT p.id,p.username,p.display_name
 FROM public.profiles p LEFT JOIN auth.users u ON u.id=p.id
 WHERE auth.uid() IS NOT NULL
 AND length(trim(query)) BETWEEN 3 AND 120
 AND p.id<>auth.uid()
 AND (lower(p.username)=lower(trim(leading '@' from trim(query)))
      OR (p.cf_email_discoverable = true AND position('@' in query)>0 AND lower(u.email)=lower(trim(query))))
 LIMIT 1;
$$;
REVOKE ALL ON FUNCTION public.cf_find_traveler(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cf_find_traveler(text) TO authenticated;

CREATE TABLE IF NOT EXISTS public.cf_postcards (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 author_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 recipient_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
 destination text NOT NULL CHECK (length(trim(destination)) BETWEEN 1 AND 100),
 message text NOT NULL CHECK (length(trim(message)) BETWEEN 1 AND 1500),
 visibility text NOT NULL CHECK (visibility IN ('public','friends','private','direct')),
 image_path text,
 created_at timestamptz NOT NULL DEFAULT now(),
 CONSTRAINT cf_direct_recipient CHECK ((visibility='direct' AND recipient_id IS NOT NULL AND recipient_id<>author_id) OR (visibility<>'direct' AND recipient_id IS NULL)),
 CONSTRAINT cf_image_own_folder CHECK (image_path IS NULL OR split_part(image_path,'/',1)=author_id::text)
);
-- Return only safe public profile fields for visible social connections.
CREATE OR REPLACE FUNCTION public.cf_social_profiles(ids uuid[])
RETURNS TABLE(id uuid, username text, display_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
 SELECT p.id, p.username, p.display_name
 FROM public.profiles p
 WHERE auth.uid() IS NOT NULL
   AND p.id = ANY(ids)
   AND coalesce(array_length(ids, 1), 0) <= 100;
$$;
REVOKE ALL ON FUNCTION public.cf_social_profiles(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cf_social_profiles(uuid[]) TO authenticated;

CREATE INDEX IF NOT EXISTS cf_postcards_author_date ON public.cf_postcards(author_id,created_at DESC);
CREATE INDEX IF NOT EXISTS cf_postcards_feed_date ON public.cf_postcards(created_at DESC);
ALTER TABLE public.cf_postcards ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "cf postcards view" ON public.cf_postcards;
CREATE POLICY "cf postcards view" ON public.cf_postcards FOR SELECT TO authenticated USING (
 author_id=auth.uid() OR visibility='public'
 OR (visibility='friends' AND app.cf_are_friends(auth.uid(),author_id))
 OR (visibility='direct' AND recipient_id=auth.uid() AND app.cf_are_friends(auth.uid(),author_id))
);
DROP POLICY IF EXISTS "cf postcards create" ON public.cf_postcards;
CREATE POLICY "cf postcards create" ON public.cf_postcards FOR INSERT TO authenticated WITH CHECK (
 author_id=auth.uid() AND (visibility<>'direct' OR app.cf_are_friends(auth.uid(),recipient_id))
);
DROP POLICY IF EXISTS "cf postcards delete" ON public.cf_postcards;
CREATE POLICY "cf postcards delete" ON public.cf_postcards FOR DELETE TO authenticated USING (author_id=auth.uid());

CREATE TABLE IF NOT EXISTS public.cf_postcard_likes (
 postcard_id uuid NOT NULL REFERENCES public.cf_postcards(id) ON DELETE CASCADE,
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 created_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(postcard_id,user_id)
);
ALTER TABLE public.cf_postcard_likes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "cf likes read" ON public.cf_postcard_likes;
CREATE POLICY "cf likes read" ON public.cf_postcard_likes FOR SELECT TO authenticated USING
 (EXISTS (SELECT 1 FROM public.cf_postcards p WHERE p.id=postcard_id));
DROP POLICY IF EXISTS "cf likes create" ON public.cf_postcard_likes;
CREATE POLICY "cf likes create" ON public.cf_postcard_likes FOR INSERT TO authenticated WITH CHECK
 (user_id=auth.uid() AND EXISTS(SELECT 1 FROM public.cf_postcards p WHERE p.id=postcard_id));
DROP POLICY IF EXISTS "cf likes remove" ON public.cf_postcard_likes;
CREATE POLICY "cf likes remove" ON public.cf_postcard_likes FOR DELETE TO authenticated USING (user_id=auth.uid());

CREATE TABLE IF NOT EXISTS public.cf_postcard_comments (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 postcard_id uuid NOT NULL REFERENCES public.cf_postcards(id) ON DELETE CASCADE,
 author_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
 body text NOT NULL CHECK(length(trim(body)) BETWEEN 1 AND 500),
 created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS cf_comments_postcard_date ON public.cf_postcard_comments(postcard_id,created_at);
ALTER TABLE public.cf_postcard_comments ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "cf comments read" ON public.cf_postcard_comments;
CREATE POLICY "cf comments read" ON public.cf_postcard_comments FOR SELECT TO authenticated USING
 (EXISTS (SELECT 1 FROM public.cf_postcards p WHERE p.id=postcard_id));
DROP POLICY IF EXISTS "cf comments create" ON public.cf_postcard_comments;
CREATE POLICY "cf comments create" ON public.cf_postcard_comments FOR INSERT TO authenticated WITH CHECK
 (author_id=auth.uid() AND EXISTS(SELECT 1 FROM public.cf_postcards p WHERE p.id=postcard_id));
DROP POLICY IF EXISTS "cf comments remove" ON public.cf_postcard_comments;
CREATE POLICY "cf comments remove" ON public.cf_postcard_comments FOR DELETE TO authenticated USING (author_id=auth.uid());

-- Dedicated private bucket. Access depends on the matching postcard's RLS.
INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
VALUES ('postcards','postcards',false,10485760,ARRAY['image/jpeg','image/png','image/webp'])
ON CONFLICT(id) DO UPDATE SET public=false,file_size_limit=10485760,allowed_mime_types=EXCLUDED.allowed_mime_types;
DROP POLICY IF EXISTS "cf postcard upload" ON storage.objects;
CREATE POLICY "cf postcard upload" ON storage.objects FOR INSERT TO authenticated WITH CHECK
 (bucket_id='postcards' AND (storage.foldername(name))[1]=auth.uid()::text);
DROP POLICY IF EXISTS "cf postcard read" ON storage.objects;
CREATE POLICY "cf postcard read" ON storage.objects FOR SELECT TO authenticated USING
 (bucket_id='postcards' AND EXISTS(SELECT 1 FROM public.cf_postcards p WHERE p.image_path=name));
DROP POLICY IF EXISTS "cf postcard remove own" ON storage.objects;
CREATE POLICY "cf postcard remove own" ON storage.objects FOR DELETE TO authenticated USING
 (bucket_id='postcards' AND (storage.foldername(name))[1]=auth.uid()::text);

-- Allow authenticated clients to access new tables (RLS still applies).
GRANT SELECT,INSERT,DELETE ON public.cf_postcards,public.cf_postcard_likes,public.cf_postcard_comments TO authenticated;

-- Legacy invitation redemption is deliberately not modified by this migration.
-- Retire its RPC after checking for existing clients that may still use it.

-- NOTE: The existing app UI does not yet offer a toggle for cf_email_discoverable.
-- Users can be found by username immediately. Email lookup remains off until
-- an explicit per-user opt-in control is implemented and tested.
-- The current app uses profile links via username lookup.
