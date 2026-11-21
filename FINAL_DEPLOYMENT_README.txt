Catching Flights V4.3.4 settings release

IMPORTANT: Run FINAL_DATABASE_MIGRATION.sql in Supabase SQL Editor before deploying the website files. It is additive and does not rerun the older setup script. Confirm it succeeds before uploading the site.

New features:
- Me -> Profile, privacy & postcards: visible profile URL, copy/share controls, email discovery opt-in (OFF by default), default privacy for new postcards (Private by default).
- Existing postcards: owner-only Edit / privacy action for destination, message, audience and direct recipient.
- Postcard audience changes enforced by Supabase RLS, subject to existing project policies.

Limits and cautions:
- New-postcard default is saved locally on each device, not synchronized across devices.
- Profile sharing requires an existing username.
- Email search requires the recipient to enable email discovery.
- No live Supabase or browser integration tests have been performed. Verify with two accounts, including a private postcard and a public-to-private transition, before leaving the deployment unattended.
- Keep the previous Netlify deploy available for rollback. Database migration is additive and should not require rollback.

Deploy: upload the CONTENTS of this directory to the repository root, not the directory itself. Keep Netlify publish directory set to '.'.
