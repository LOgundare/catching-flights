BEGIN;
-- Owner-only core edits, even if itinerary collaboration is enabled.
CREATE OR REPLACE FUNCTION public.cf_edit_group_trip(p_id uuid,p_title text,p_country text,p_start date,p_end date,p_deadline date,p_editable boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT EXISTS (SELECT 1 FROM public.shared_trips WHERE id=p_id AND owner=auth.uid()) THEN RAISE EXCEPTION 'Only the organizer can edit this trip'; END IF;
 IF coalesce(length(trim(p_title)),0) NOT BETWEEN 1 AND 80 OR coalesce(length(trim(p_country)),0) NOT BETWEEN 1 AND 120 OR (p_end IS NOT NULL AND p_start IS NULL) OR p_end < p_start OR p_deadline > p_start THEN RAISE EXCEPTION 'Invalid trip details'; END IF;
 UPDATE public.shared_trips SET title=trim(p_title), country=trim(p_country), start_date=p_start,end_date=p_end,editable=coalesce(p_editable,false),updated_at=now(), plan=jsonb_set(CASE WHEN country IS DISTINCT FROM trim(p_country) THEN coalesce(plan,'{}'::jsonb)-'cover' ELSE coalesce(plan,'{}'::jsonb) END,'{rsvp_deadline}',coalesce(to_jsonb(p_deadline),'null'::jsonb),true) WHERE id=p_id AND owner=auth.uid();
END $$;
REVOKE ALL ON FUNCTION public.cf_edit_group_trip(uuid,text,text,date,date,date,boolean) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.cf_edit_group_trip(uuid,text,text,date,date,date,boolean) TO authenticated;
-- Restrictive policy combines with existing permissive policies.
DROP POLICY IF EXISTS "cf core trip owner guard" ON public.shared_trips;
CREATE POLICY "cf core trip owner guard" ON public.shared_trips AS RESTRICTIVE FOR UPDATE TO authenticated USING(owner=auth.uid()) WITH CHECK(owner=auth.uid());
-- Prevent arbitrary outbound push destinations and cross-account endpoint takeover.
CREATE OR REPLACE FUNCTION public.cf_save_push_subscription(p_endpoint text,p_p256dh text,p_auth text,p_device text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in first'; END IF;
 IF p_endpoint !~ '^https://(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|web\.push\.apple\.com|[a-zA-Z0-9-]+\.push\.apple\.com|[a-zA-Z0-9-]+\.notify\.windows\.com)/' THEN RAISE EXCEPTION 'Unsupported push provider'; END IF;
 INSERT INTO public.cf_push_subscriptions(user_id,endpoint,p256dh,auth,device) VALUES(auth.uid(),p_endpoint,p_p256dh,p_auth,left(p_device,120)) ON CONFLICT(endpoint) DO UPDATE SET p256dh=excluded.p256dh,auth=excluded.auth,device=excluded.device WHERE cf_push_subscriptions.user_id=auth.uid();
 IF NOT FOUND THEN RAISE EXCEPTION 'Disconnect notifications from the previous account first'; END IF;
END $$;
REVOKE ALL ON FUNCTION public.cf_save_push_subscription(text,text,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.cf_save_push_subscription(text,text,text,text) TO authenticated;
COMMIT;
