// Catching Flights: send-push
// Runs on Supabase whenever a row is added to cf_notifications (a Database Webhook calls it).
// It sends an activity-specific preview to every phone that person turned notifications on for.
//
// Secrets it needs (Supabase > Edge Functions > Secrets):
//   VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY, VAPID_SUBJECT (mailto:you@example.com), CF_PUSH_SECRET
// SUPABASE_URL and the project's secret key are provided by Supabase automatically.
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const SECRET = Deno.env.get("CF_PUSH_SECRET") || "";
const VAPID_PUBLIC = Deno.env.get("VAPID_PUBLIC_KEY") || "";
const VAPID_PRIVATE = Deno.env.get("VAPID_PRIVATE_KEY") || "";
const VAPID_SUBJECT = Deno.env.get("VAPID_SUBJECT") || "mailto:hello@catching-flights.netlify.app";

// Activity-specific previews; never include private record contents.
const clip = (s: unknown, n = 40) => { const t = String(s ?? "").replace(/[\r\n\t]+/g, " ").trim(); return t.length > n ? t.slice(0, n - 1) + "…" : t; };
function message(kind: string, who: string) {
  const previews: Record<string, string> = {
    postcard_like: `${who} liked your postcard.`,
    postcard_comment: `${who} commented on your postcard.`,
    postcard_direct: `${who} sent you a postcard.`,
    friend_request: `${who} sent you a friend request.`,
    friend_accepted: `${who} accepted your friend request.`,
    trip_invite: `${who} invited you to a group trip.`,
    trip_rsvp: `${who} updated their RSVP.`,
    trip_joined: `${who} joined your group trip from your invite link.`,
    trip_comment: `${who} commented on your group trip.`,
    trip_plan: `${who} added to your group trip plan.`,
    comment_reply: `${who} replied to your comment.`,
    friend_review: `${who} shared a travel review.`,
    goal_invite: `${who} invited you to a shared savings goal.`,
    goal_milestone: "Your shared savings goal reached a milestone.",
  };
  return { title: "Catching Flights", body: Object.hasOwn(previews, kind) ? previews[kind] : "You have new activity. Open the app to view it.", url: "/#notifications" };
}

// Newer projects use secret keys (SUPABASE_SECRET_KEYS); older ones the service_role key. Use whichever exists.
function serverKey(): string {
  try { const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}"); if (keys.default) return keys.default; const first = Object.values(keys)[0]; if (first) return String(first); } catch (_) { /* fall through */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
}

const reply = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  // Only the database webhook knows this secret.
  if (!SECRET || req.headers.get("x-cf-push-secret") !== SECRET) return reply(403, { error: "forbidden" });
  if (!VAPID_PUBLIC || !VAPID_PRIVATE) return reply(500, { error: "VAPID keys are not set" });

  const event = await req.json().catch(() => null);
  const n = event?.record;
  if (event?.type !== "INSERT" || event?.table !== "cf_notifications" || !n?.user_id) return reply(200, { skipped: true });
  // Comment likes only show inside the app, so phones don't buzz for every heart.
  if (n.kind === "comment_like") return reply(200, { skipped: true });

  const db = createClient(Deno.env.get("SUPABASE_URL")!, serverKey(), { auth: { persistSession: false } });
  const [subs, actor] = await Promise.all([
    db.from("cf_push_subscriptions").select("id,endpoint,p256dh,auth").eq("user_id", n.user_id),
    n.actor_id ? db.from("profiles").select("display_name,username").eq("id", n.actor_id).maybeSingle() : Promise.resolve({ data: null }),
  ]);
  if (subs.error) return reply(500, { error: subs.error.message });
  if (!subs.data?.length) return reply(200, { sent: 0 });

  const a = actor.data as { display_name?: string; username?: string } | null;
  const who = clip(a?.display_name || (a?.username ? "@" + a.username : "Someone"), 40);
  const m = message(n.kind === "trip_rsvp" && n.data?.joined ? "trip_joined" : n.kind, who);
  const payload = JSON.stringify({ ...m, tag: `${n.kind}:${n.ref_id || n.id}` });

  webpush.setVapidDetails(VAPID_SUBJECT, VAPID_PUBLIC, VAPID_PRIVATE);
  const allowed = subs.data.filter(s => { try { const u = new URL(s.endpoint); return u.protocol === "https:" && !u.username && !u.password && !u.port && /^(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|web\.push\.apple\.com|[a-z0-9-]+\.push\.apple\.com|[a-z0-9-]+\.notify\.windows\.com)$/.test(u.hostname); } catch { return false; } });
  const results = await Promise.allSettled(allowed.map((s) =>
    webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, payload, { TTL: 60 * 60 * 24, urgency: "normal" })));

  // Phones that turned notifications off or uninstalled the app answer 404 or 410: forget them.
  const gone = allowed.filter((_, i) => { const r = results[i]; return r.status === "rejected" && [404, 410].includes((r.reason as { statusCode?: number })?.statusCode ?? 0); });
  if (gone.length) await db.from("cf_push_subscriptions").delete().in("id", gone.map((g) => g.id));

  return reply(200, { sent: results.filter((r) => r.status === "fulfilled").length, removed: gone.length });
});
