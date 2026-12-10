// Catching Flights PWA: keep the app shell available offline without caching private API data.
const CACHE = 'cf-v4132-icon3';
const SHELL = ['./', './index.html', './manifest.webmanifest', './icons/favicon-32-v3.png', './icons/logo-window.png', './icons/icon-192-v3.png', './icons/icon-512-v3.png', './icons/apple-touch-icon-v3.png', './fonts/lora-latin-wght-normal.woff2', './fonts/lora-latin-wght-italic.woff2', './fonts/dm-serif-display-latin-400-normal.woff2', './fonts/dm-serif-display-latin-400-italic.woff2', './fonts/parisienne-latin-400-normal.woff2'];
self.addEventListener('install', event => {
  event.waitUntil(caches.open(CACHE).then(cache => cache.addAll(SHELL)).then(() => self.skipWaiting()));
});
self.addEventListener('activate', event => {
  event.waitUntil(caches.keys().then(keys => Promise.all(keys.filter(key => key.startsWith('cf-') && key !== CACHE).map(key => caches.delete(key)))).then(() => self.clients.claim()));
});
self.addEventListener('fetch', event => {
  const req = event.request;
  if (req.method !== 'GET' || new URL(req.url).origin !== self.location.origin) return;
  if (req.mode === 'navigate') {
    event.respondWith(fetch(req).catch(() => caches.match('./index.html')));
  } else {
    event.respondWith(fetch(req).catch(() => caches.match(req)));
  }
});

// Push notifications: show what the sender passes, and open the app at the right page when tapped.
self.addEventListener('push', event => {
  let d = {};
  try { d = event.data ? event.data.json() : {}; } catch (e) { d = { body: event.data ? event.data.text() : '' }; }
  event.waitUntil(self.registration.showNotification(d.title || 'Catching Flights', {
    body: d.body || 'You have new activity', icon: './icons/icon-192-v3.png', badge: './icons/icon-192-v3.png',
    tag: d.tag || undefined, data: { url: d.url || './#notifications' }
  }));
});
self.addEventListener('notificationclick', event => {
  event.notification.close();
  let url = new URL('./#notifications', self.registration.scope).href;
  try { const candidate = new URL(event.notification.data?.url || url, self.registration.scope); if (candidate.origin === self.location.origin && candidate.href.startsWith(self.registration.scope)) url = candidate.href; } catch (_) {}
  event.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(list => {
    const open = list.find(c => c.url.startsWith(self.registration.scope));
    if (open) return open.focus().then(c => (c && 'navigate' in c ? c.navigate(url) : c)).catch(() => self.clients.openWindow(url));
    return self.clients.openWindow(url);
  }));
});
