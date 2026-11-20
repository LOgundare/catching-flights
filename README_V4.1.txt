CATCHING FLIGHTS V4.1 - FRIENDS & POSTCARDS
==========================================
Based on Catching-Flights-V4-Complete(1).zip. Existing V4 travel, Money, Passport,
Memories, Trips and Dreams files have been retained.

WHAT IS INCLUDED
- Separate Friends and Postcards navigation.
- Friends: exact username/email search, requests, acceptance, cancellation,
  accepted friends list, shareable #u/username profile links.
- Postcards: Explore, Friends, My Collection, Inbox and Sent.
- Create public/friends/private postcards or send directly to accepted friends.
- Destination, message, optional image, flip-to-read, likes and comments.
- New Supabase SQL schema with RLS and private postcard storage.

INSTALLATION (NOT YET LIVE)
1. BACK UP your Supabase database and existing Netlify deployment.
2. Review SETUP_SUPABASE.sql. It adds tables, functions, policies and a bucket,
   updates app.can_see_profile, and disables the legacy redeem_invite RPC.
   Run once in Supabase SQL Editor. If it errors, STOP and report the exact error.
3. Check the SQL Editor output and Supabase security policies.
4. Deploy the contents of this ZIP to a Netlify preview/staging site first.
   Keep the existing config.js configuration and protect your credentials.
5. Test with two real accounts: username search, exact-email search,
   send/accept/cancel requests, profile link, public Explore visibility,
   friends-only privacy, direct postcards, images, likes, comments, and
   removal of friendship revoking private access.
6. Only then promote to your production Netlify site.

IMPORTANT LIMITATIONS
- This package has passed JavaScript syntax checks, but it has NOT been
  connected to your live Supabase or tested in a browser against your data.
- Public Explore requires a signed-in account.
- Email search matches exact email and returns only basic profile fields.
- Existing friendships are capped at 20 by your existing trigger.
- The private image bucket permits upload before a postcard record exists;
  orphaned images can remain if publishing fails. Image deletion is not
  automatically tied to postcard deletion in this version.
- Existing V4 social placeholder and disabled Claude-sharing code are left
  untouched internally; the new Friends view replaces their visible UI.
- Public profiles show public postcards, not the owner's private travel data.

IOS / IPADOS HOME SCREEN APP
- The included manifest, Apple touch icon, standalone display settings and service worker make this an installable PWA.
- After staging/deploying over HTTPS, open the site in Safari on iPhone/iPad, tap Share > Add to Home Screen > Add.
- The app launches from its icon without the normal Safari address bar.
- Basic app shell can load offline; Supabase-backed features still require a connection.
- No App Store submission or Apple developer account is needed.
- Test iOS sign-in and deep links from the Home Screen before production launch.
