-- Catching Flights: fixes "permission denied for table friendships" when sending a friend request.
-- Works for the version already live, with no deploy needed. Safe to run more than once.
-- The app sends who the request is from and that it is pending; the database only allowed "who it's to".
-- This allows those two fields, while still forcing every new request to start as pending and come from you.
GRANT INSERT (requester, addressee, status) ON public.friendships TO authenticated;
DROP POLICY IF EXISTS "send request" ON public.friendships;
CREATE POLICY "send request" ON public.friendships FOR INSERT TO authenticated
  WITH CHECK (requester = auth.uid() AND status = 'pending');
