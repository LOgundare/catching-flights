-- Catching Flights V4.9 test migration.
-- Your test branch and live site share one Supabase database, so this applies to both. Safe for the live app.
-- Run after the existing group-trip migrations. Safe to run more than once.
-- Does not change or delete existing trip or postcard records.
BEGIN;

CREATE TABLE IF NOT EXISTS public.cf_trip_album (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  trip_id uuid NOT NULL REFERENCES public.shared_trips(id) ON DELETE CASCADE,
  author_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  path text NOT NULL UNIQUE,
  caption text CHECK (caption IS NULL OR char_length(caption) <= 180),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT cf_trip_album_path_owner CHECK (
    split_part(path,'/',1) = trip_id::text
    AND split_part(path,'/',2) = author_id::text
  )
);
CREATE INDEX IF NOT EXISTS cf_trip_album_trip_date ON public.cf_trip_album(trip_id,created_at DESC);
ALTER TABLE public.cf_trip_album ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.cf_trip_album FROM anon,authenticated;
GRANT SELECT,INSERT,DELETE ON public.cf_trip_album TO authenticated;

-- Existing app.can_see_trip must already be installed by group-trip setup.
DROP POLICY IF EXISTS "cf trip album read" ON public.cf_trip_album;
CREATE POLICY "cf trip album read" ON public.cf_trip_album
FOR SELECT TO authenticated USING (app.can_see_trip(trip_id));
DROP POLICY IF EXISTS "cf trip album add" ON public.cf_trip_album;
CREATE POLICY "cf trip album add" ON public.cf_trip_album
FOR INSERT TO authenticated WITH CHECK (
  author_id=auth.uid() AND app.can_see_trip(trip_id)
  AND (EXISTS(SELECT 1 FROM public.shared_trips t WHERE t.id=trip_id AND t.owner=auth.uid())
       OR EXISTS(SELECT 1 FROM public.trip_members m
                 WHERE m.trip_id=cf_trip_album.trip_id AND m.user_id=auth.uid() AND m.status IN ('going','maybe')))
);
DROP POLICY IF EXISTS "cf trip album delete" ON public.cf_trip_album;
CREATE POLICY "cf trip album delete" ON public.cf_trip_album
FOR DELETE TO authenticated USING (author_id=auth.uid());

INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
VALUES ('trip-albums','trip-albums',false,10485760,ARRAY['image/jpeg','image/png','image/webp'])
ON CONFLICT (id) DO UPDATE SET public=false,file_size_limit=10485760,
 allowed_mime_types=EXCLUDED.allowed_mime_types;

DROP POLICY IF EXISTS "cf album upload" ON storage.objects;
CREATE POLICY "cf album upload" ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
 bucket_id='trip-albums'
 AND (storage.foldername(name))[2]=auth.uid()::text
 AND EXISTS(SELECT 1 FROM public.shared_trips t
            WHERE t.id::text=(storage.foldername(name))[1]
            AND (t.owner=auth.uid() OR EXISTS(
                SELECT 1 FROM public.trip_members m WHERE m.trip_id=t.id
                AND m.user_id=auth.uid() AND m.status IN ('going','maybe'))))
);
DROP POLICY IF EXISTS "cf album read" ON storage.objects;
CREATE POLICY "cf album read" ON storage.objects FOR SELECT TO authenticated
USING (
 bucket_id='trip-albums'
 AND EXISTS(SELECT 1 FROM public.cf_trip_album p WHERE p.path=name AND app.can_see_trip(p.trip_id))
);
DROP POLICY IF EXISTS "cf album delete own" ON storage.objects;
CREATE POLICY "cf album delete own" ON storage.objects FOR DELETE TO authenticated
USING (
 bucket_id='trip-albums'
 AND (storage.foldername(name))[2]=auth.uid()::text
 AND EXISTS(SELECT 1 FROM public.cf_trip_album p WHERE p.path=name AND p.author_id=auth.uid())
);

-- Restore explicit permissions without disabling RLS.
GRANT SELECT,DELETE ON public.cf_postcards,public.cf_postcard_comments TO authenticated;
DROP POLICY IF EXISTS "cf postcards delete" ON public.cf_postcards;
CREATE POLICY "cf postcards delete" ON public.cf_postcards FOR DELETE TO authenticated
USING (author_id=auth.uid());
DROP POLICY IF EXISTS "cf comments remove" ON public.cf_postcard_comments;
CREATE POLICY "cf comments remove" ON public.cf_postcard_comments FOR DELETE TO authenticated
USING (author_id=auth.uid() OR EXISTS(
 SELECT 1 FROM public.cf_postcards p WHERE p.id=postcard_id AND p.author_id=auth.uid()));
-- Postcard storage deletion is limited to the uploading user's folder.
DROP POLICY IF EXISTS "cf postcard remove own" ON storage.objects;
CREATE POLICY "cf postcard remove own" ON storage.objects FOR DELETE TO authenticated
USING (bucket_id='postcards' AND (storage.foldername(name))[1]=auth.uid()::text);
COMMIT;
