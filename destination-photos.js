// Destination photo search for signed-in Catching Flights users only.
// Requests without a valid Supabase sign-in are refused, so nobody else can use up the Unsplash limit or Netlify credits.
const SUPABASE_URL = process.env.SUPABASE_URL || "https://foipvzxopsdcjcbuihuq.supabase.co";
const SUPABASE_PUBLISHABLE_KEY = process.env.SUPABASE_PUBLISHABLE_KEY || "sb_publishable_RCENUERb-Cp5vMBjioIw_w_ywE0rxeM";
const json = (statusCode, body, extra = {}) => ({ statusCode, headers: { "Content-Type": "application/json", ...extra }, body: JSON.stringify(body) });

async function signedIn(event) {
  const auth = event.headers?.authorization || event.headers?.Authorization || "";
  const token = auth.startsWith("Bearer ") ? auth.slice(7).trim() : "";
  if (!token || token.length > 4096) return false;
  try {
    const r = await fetch(SUPABASE_URL + "/auth/v1/user", { headers: { apikey: SUPABASE_PUBLISHABLE_KEY, Authorization: "Bearer " + token } });
    return r.ok;
  } catch (e) { return false; }
}

exports.handler = async (event) => {
  if (event.httpMethod && event.httpMethod !== "GET") return json(405, { error: "Method not allowed" });
  const key = process.env.UNSPLASH_ACCESS_KEY;
  if (!key) return json(503, { error: "Unsplash not configured" });
  if (!(await signedIn(event))) return json(401, { error: "Sign in to search photos" });
  // A photo was chosen as a cover: report it to Unsplash, as their API guidelines require.
  const track = String(event.queryStringParameters?.track || "");
  if (track) {
    if (!/^[A-Za-z0-9_-]{5,40}$/.test(track)) return json(400, { error: "Bad photo id" });
    try {
      const r = await fetch("https://api.unsplash.com/photos/" + track + "/download", { headers: { Authorization: "Client-ID " + key, "Accept-Version": "v1" } });
      return json(r.ok ? 200 : 502, { ok: r.ok });
    } catch (e) { return json(502, { ok: false }); }
  }
  const q = String(event.queryStringParameters?.q || "").trim().slice(0, 120);
  if (!q) return json(400, { error: "Missing destination" });
  try {
    const response = await fetch("https://api.unsplash.com/search/photos?per_page=9&orientation=landscape&query=" + encodeURIComponent(q), { headers: { Authorization: "Client-ID " + key, "Accept-Version": "v1" } });
    if (!response.ok) return json(502, { error: "Photo provider unavailable" });
    const data = await response.json();
    const photos = (data.results || []).map(x => ({ id: x.id, url: x.urls?.regular, thumb: x.urls?.small, alt: x.alt_description || "", photographer: x.user?.name || "Unsplash photographer", photographerUrl: (x.user?.links?.html || "https://unsplash.com") + "?utm_source=catching_flights&utm_medium=referral" })).filter(x => x.url);
    return json(200, { photos }, { "Cache-Control": "private, max-age=3600" });
  } catch (e) { return json(502, { error: "Photo lookup failed" }); }
};
