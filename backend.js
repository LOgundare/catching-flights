/* Catching Flights: sign-in and storage on Supabase.
   Presents the same small interface the app already uses (window.claude.use),
   so the app code stays the same. */
(function () {
  "use strict";
  const cfg = window.CF_CONFIG;
  const sb = window.supabase.createClient(cfg.url, cfg.key, { auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true } });
  window.CFSupabase = sb;
  const $ = (s) => document.querySelector(s);
  const esc = (v) => String(v == null ? "" : v).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

  /* ---------- sign-in screen ---------- */
  let pendingEmail = "";
  function authScreen(step, msg) {
    document.documentElement.dataset.skin = document.documentElement.dataset.skin || "sunset";
    if (!$("#cf-auth-style")) {
      const st = document.createElement("style"); st.id = "cf-auth-style";
      st.textContent = `
        #cf-auth { position: fixed; inset: 0; z-index: 60; overflow: auto; display: grid; place-items: center; padding: max(24px, env(safe-area-inset-top)) 24px max(24px, env(safe-area-inset-bottom));
          background: linear-gradient(180deg, #FFD9BF 0%, #FAD0DA 34%, #D9D0F4 66%, #C4E0F3 100%); color: #2E2A3B; font-family: "Lora", Georgia, serif; }
        #cf-auth .wrap { width: min(380px, 100%); text-align: center; }
        #cf-auth img { display: block; margin: 0 auto; width: 84px; height: 84px; border-radius: 22px; box-shadow: 0 12px 30px rgba(90, 80, 130, .22); border: 2px solid rgba(255,255,255,.8); }
        #cf-auth h1 { font-family: "DM Serif Display", Georgia, serif; font-style: italic; font-weight: 400; font-size: clamp(40px, 11vw, 52px); line-height: 1.05; margin: 18px 0 0; }
        #cf-auth .card { margin-top: 28px; background: rgba(255, 255, 255, .7); backdrop-filter: blur(14px); -webkit-backdrop-filter: blur(14px); border: 1px solid rgba(255,255,255,.85); color: #2E2A3B; border-radius: 28px; padding: 26px 22px 22px; text-align: left; box-shadow: 0 20px 50px rgba(90, 80, 130, .18); }
        #cf-auth .card p { margin: 0 0 16px; font-size: 16px; color: #5A5466; }
        #cf-auth label { display: block; font-size: 13px; font-weight: 600; color: #6F6878; margin-bottom: 6px; }
        #cf-auth input { width: 100%; min-height: 52px; border: 1.5px solid #E9E2EC; border-radius: 16px; padding: 12px 16px; font: inherit; font-size: 17px; color: #2E2A3B; background: rgba(255, 255, 255, .7); }
        #cf-auth input:focus { outline: none; border-color: #B7A6E8; box-shadow: 0 0 0 4px rgba(183,166,232,.28); }
        #cf-auth input.code { text-align: center; font-size: 28px; letter-spacing: .32em; padding-left: calc(16px + .32em); font-variant-numeric: tabular-nums; }
        #cf-auth button.go { width: 100%; min-height: 52px; margin-top: 14px; border: 0; border-radius: 999px; font: inherit; font-size: 17px; font-weight: 700; color: #2E2A3B; cursor: pointer; background: linear-gradient(135deg, #FFB88A 0%, #F4A3B8 38%, #B7A6E8 72%, #9CCBEA 100%); }
        #cf-auth button.go:disabled { opacity: .6; }
        #cf-auth button.link { display: block; margin: 14px auto 0; border: 0; background: none; font: inherit; font-size: 15px; color: #5B68B0; cursor: pointer; font-weight: 600; }
        #cf-auth .msg { min-height: 0; margin: 10px 0 0; font-size: 14px; color: #B4542C; }
        #cf-auth .msg:empty { display: none; }`;
      document.head.appendChild(st);
    }
    let el = $("#cf-auth"); if (!el) { el = document.createElement("div"); el.id = "cf-auth"; document.body.appendChild(el); }
    el.innerHTML = `<div class="wrap">
      <img src="icons/icon-192.png" alt="">
      <h1>Catching Flights</h1>
      <div class="card">
        ${step === "code" ? `
          <form id="cf-code-form">
            <p>Enter the code we sent to <strong>${esc(pendingEmail)}</strong>.</p>
            <label for="cf-code">Code</label>
            <input id="cf-code" class="code" name="code" type="text" inputmode="numeric" autocomplete="one-time-code" pattern="[0-9]{6,8}" maxlength="8" required placeholder="000000">
            <div class="msg" id="cf-msg" aria-live="polite">${esc(msg || "")}</div>
            <button class="go" type="submit">Sign in</button>
            <button type="button" class="link" id="cf-back">Use a different email</button>
          </form>`
        : `
          <form id="cf-email-form">
            ${/^#join\//.test(location.hash) ? `<p><strong>You've been invited on a trip.</strong> Sign in or create an account to see it.</p>` : ""}
            <p>Enter your email. No password needed.</p>
            <label for="cf-email">Email</label>
            <input id="cf-email" name="email" type="text" inputmode="email" autocapitalize="none" autocorrect="off" autocomplete="email" required placeholder="you@example.com">
            <div class="msg" id="cf-msg" aria-live="polite">${esc(msg || "")}</div>
            <button class="go" type="submit">Continue</button>
          </form>`}
      </div></div>`;
    const ef = $("#cf-email-form");
    if (ef) ef.addEventListener("submit", async (e) => {
      e.preventDefault(); e.stopPropagation();
      const email = $("#cf-email").value.trim(); const btn = ef.querySelector("button[type=submit]");
      if (!/^\S+@\S+\.\S+$/.test(email)) { $("#cf-msg").textContent = "Check the email address and try again."; return; }
      btn.disabled = true; btn.textContent = "Sending…";
      const { error } = await sb.auth.signInWithOtp({ email, options: { shouldCreateUser: true, emailRedirectTo: location.origin + location.pathname + location.hash } });
      if (error) { authScreen("email", /rate|seconds/i.test(error.message) ? "Too many tries. Wait a minute, then try again." : "That didn't send: " + error.message); return; }
      pendingEmail = email; authScreen("code");
    });
    const cf = $("#cf-code-form");
    if (cf) {
      cf.addEventListener("submit", async (e) => {
        e.preventDefault(); e.stopPropagation();
        const token = $("#cf-code").value.trim(); const btn = cf.querySelector("button[type=submit]");
        btn.disabled = true; btn.textContent = "Checking…";
        const { error } = await sb.auth.verifyOtp({ email: pendingEmail, token, type: "email" });
        if (error) authScreen("code", "That code didn't work. Check it, or send a new one.");
      });
      $("#cf-back").addEventListener("click", () => authScreen("email"));
      $("#cf-code").focus();
    }
  }

  /* ---------- private data: one row per item ---------- */
  const SPLIT = { places: { items: "place" }, trips: { items: "trip" }, memories: { visits: "visit", photos: "photo" } };
  const SINGLE = ["money", "rewards", "prefs"];
  let uid = null, session = null;
  const known = new Map();           // "kind|item_id" -> JSON last seen on the server
  const listeners = {};              // doc -> [fn]
  let rowsByKind = {};
  let lastLoad = 0, loading = null;

  async function loadAll() {
    if (loading) return loading;
    loading = (async () => {
      const { data, error } = await sb.from("private_docs").select("kind,item_id,data").eq("user_id", uid);
      if (error) throw error;
      rowsByKind = {}; known.clear();
      data.forEach((r) => { (rowsByKind[r.kind] = rowsByKind[r.kind] || []).push(r); known.set(r.kind + "|" + r.item_id, JSON.stringify(r.data)); });
      lastLoad = Date.now();
    })();
    try { await loading; } finally { loading = null; }
  }
  function assemble(doc) {
    if (SINGLE.includes(doc)) { const r = (rowsByKind[doc] || [])[0]; return r ? r.data : null; }
    const spec = SPLIT[doc]; const out = {}; let any = false;
    Object.entries(spec).forEach(([field, kind]) => {
      const rows = (rowsByKind[kind] || []).slice().sort((a, b) => (a.data._o || 0) - (b.data._o || 0));
      if (rows.length) any = true;
      out[field] = rows.map((r) => { const d = Object.assign({}, r.data); delete d._o; return d; });
    });
    return any ? out : null;
  }
  function fire(doc) {
    const body = assemble(doc);
    (listeners[doc] || []).forEach((fn) => fn({ exists: !!body, data: () => body, metadata: { fromCache: false, hasPendingWrites: false } }));
  }
  async function saveDoc(doc, body) {
    const up = [], del = [];
    const now = new Date().toISOString();
    if (SINGLE.includes(doc)) {
      const js = JSON.stringify(body);
      if (known.get(doc + "|main") !== js) up.push({ user_id: uid, kind: doc, item_id: "main", data: body, updated_at: now });
    } else {
      Object.entries(SPLIT[doc]).forEach(([field, kind]) => {
        const seen = new Set();
        (body[field] || []).forEach((item, i) => {
          if (!item || !item.id) return;
          const d = Object.assign({}, item, { _o: i }); const key = kind + "|" + item.id; seen.add(key);
          if (known.get(key) !== JSON.stringify(d)) up.push({ user_id: uid, kind, item_id: String(item.id), data: d, updated_at: now });
        });
        // only remove rows this device knew about, so items added on another device are never wiped
        known.forEach((_, key) => { if (key.startsWith(kind + "|") && !seen.has(key)) del.push([kind, key.slice(kind.length + 1)]); });
      });
    }
    if (up.length) {
      const { error } = await sb.from("private_docs").upsert(up, { onConflict: "user_id,kind,item_id" });
      if (error) throw { code: "unavailable", message: error.message };
      up.forEach((r) => known.set(r.kind + "|" + r.item_id, JSON.stringify(r.data)));
    }
    const byKind = {};
    del.forEach(([k, id]) => (byKind[k] = byKind[k] || []).push(id));
    for (const k of Object.keys(byKind)) {
      const { error } = await sb.from("private_docs").delete().eq("user_id", uid).eq("kind", k).in("item_id", byKind[k]);
      if (error) throw { code: "unavailable", message: error.message };
      byKind[k].forEach((id) => known.delete(k + "|" + id));
    }
  }
  const db = {
    doc(path) {
      const doc = path.split("/").pop();
      return {
        onSnapshot(next, err) {
          (listeners[doc] = listeners[doc] || []).push(next);
          loadAll().then(() => fire(doc)).catch(() => err && err({ code: "unavailable" }));
          return () => {};
        },
        set: (body) => saveDoc(doc, body)
      };
    },
    collection() { return { onSnapshot() { return () => {}; }, doc() { return { set: async () => {}, update: async () => {}, delete: async () => {} }; } }; }
  };
  // pick up changes made on another device when the app comes back to the front
  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState !== "visible" || !uid || Date.now() - lastLoad < 20000) return;
    loadAll().then(() => Object.keys(listeners).forEach(fire)).catch(() => {});
  });

  /* ---------- photos ---------- */
  const urls = new Map(); let queue = new Set(), timer = null;
  window.CFBlob = {
    url(id) {
      if (!id) return "";
      if (/^(img\/|data:|blob:|https?:)/.test(id)) return id;
      if (urls.has(id)) return urls.get(id);
      queue.add(id);
      if (!timer) timer = setTimeout(async () => {
        const paths = [...queue]; queue = new Set(); timer = null;
        const { data } = await sb.storage.from("photos").createSignedUrls(paths, 60 * 60 * 24);
        (data || []).forEach((d) => { if (d.signedUrl) urls.set(d.path, d.signedUrl); });
        paths.forEach((p) => { if (!urls.has(p)) urls.set(p, "data:image/gif;base64,R0lGODlhAQABAAAAACH5BAEKAAEALAAAAAABAAEAAAICTAEAOw=="); });
        if (window.CFRerender) window.CFRerender();
      }, 40);
      return "data:image/gif;base64,R0lGODlhAQABAAAAACH5BAEKAAEALAAAAAABAAEAAAICTAEAOw==";
    }
  };
  const assets = {
    async upload(blob) {
      const ext = /png/.test(blob.type) ? "png" : /webp/.test(blob.type) ? "webp" : "jpg";
      const path = `${uid}/private/${crypto.randomUUID()}.${ext}`;
      const { error } = await sb.storage.from("photos").upload(path, blob, { contentType: blob.type || "image/jpeg", cacheControl: "31536000" });
      if (error) throw error;
      try { urls.set(path, URL.createObjectURL(blob)); } catch (e) {}
      return { id: path };
    },
    async delete(id) { await sb.storage.from("photos").remove([id]); }
  };

  /* ---------- hand the app its services ---------- */
  function startApp() {
    const services = {
      db, assets, sample: null,
      user: { me: async () => ({ id: uid, name: "" }) }
    };
    window.claude = { use: async (name) => services[name] ?? null };
    window.CFAccessToken = async () => { try { const r = await sb.auth.getSession(); return (r.data && r.data.session && r.data.session.access_token) || ""; } catch (e) { return ""; } };
    window.CFAccount = { email: session.user.email || "", signOut: async () => { await sb.auth.signOut(); location.reload(); } };
    const a = $("#cf-auth"); if (a) a.remove();
    window.CFBoot();
  }
  let started = false;
  sb.auth.onAuthStateChange((event, s) => {
    if (s && !started) { started = true; session = s; uid = s.user.id; setTimeout(startApp, 0); }
    else if (!s && started) location.reload();
  });
  sb.auth.getSession().then(({ data }) => { if (!data.session && !started) authScreen("email"); });

  if ("serviceWorker" in navigator && location.protocol === "https:") navigator.serviceWorker.register("sw.js").catch(() => {});
})();
