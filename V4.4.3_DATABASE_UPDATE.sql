-- Catching Flights V4.4.3 database update. Run once in Supabase > SQL Editor. Safe to run more than once.
-- 1. Fixes "permission denied for table shared_trips" on Plan together.
--    Newer Supabase projects don't give the app automatic access to tables, and these two never got it explicitly.
--    Row Level Security still decides which rows each person can see or change.
GRANT SELECT, INSERT, DELETE ON public.shared_trips TO authenticated;
GRANT UPDATE (title, country, start_date, end_date, plan, updated_at) ON public.shared_trips TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.goals TO authenticated;
GRANT UPDATE (name, target, by_date, trip_id) ON public.goals TO authenticated;

-- 2. Lets you delete comments on your own postcards (and your own comments anywhere).
DROP POLICY IF EXISTS "cf comments remove" ON public.cf_postcard_comments;
CREATE POLICY "cf comments remove" ON public.cf_postcard_comments FOR DELETE TO authenticated USING (
  author_id = auth.uid()
  OR EXISTS (SELECT 1 FROM public.cf_postcards p WHERE p.id = postcard_id AND p.author_id = auth.uid())
);
