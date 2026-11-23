// Catching Flights PWA: keep the app shell available offline without caching private API data.
const CACHE = 'cf-v49-journal-album-delete';
const SHELL = ['./', './index.html', './manifest.webmanifest', './icons/icon-192.png', './icons/icon-512.png', './icons/apple-touch-icon.png', './fonts/lora-latin-wght-normal.woff2', './fonts/lora-latin-wght-italic.woff2', './fonts/dm-serif-display-latin-400-normal.woff2', './fonts/dm-serif-display-latin-400-italic.woff2', './fonts/parisienne-latin-400-normal.woff2'];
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
