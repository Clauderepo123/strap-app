// Lets the app open without internet (Android and browsers; the iPhone app doesn't use this).
// The newest version always comes from the internet when there is one; the saved copy is only for when
// there isn't, or when it takes too long.
const NAME = 'strap-app', HOME = new URL('./', self.location).href;
const isApp = u => u.origin === self.location.origin && /\/(ble-shim|relay-crypto)\.js$/.test(u.pathname);
async function keep(key, res) {
  if (!res.ok) return;
  const c = await caches.open(NAME), path = new URL(key).pathname;
  await c.put(key, res);
  for (const r of await c.keys()) if (r.url !== key && new URL(r.url).pathname === path) await c.delete(r);   // older versions of the same file
}
async function fill() {
  const res = await fetch(HOME, { cache: 'no-cache' }), html = await res.clone().text();
  for (const m of html.matchAll(/<script src="([^"]+)"/g)) { const u = new URL(m[1], HOME).href; await keep(u, await fetch(u)); }
  await keep(HOME, res);
}
self.addEventListener('install', e => { self.skipWaiting(); e.waitUntil(fill()); });
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
self.addEventListener('fetch', e => {
  const u = new URL(e.request.url), page = e.request.mode === 'navigate' && u.href.split(/[?#]/)[0] === HOME;
  if (e.request.method !== 'GET' || !(page || isApp(u))) return;   // everything else goes straight to the internet
  const key = page ? HOME : u.href;
  e.respondWith((async () => {
    // Script addresses carry their version, so a saved one is never out of date.
    if (!page && u.search) { const r = await caches.open(NAME).then(c => c.match(key)); if (r) return r; }
    const live = fetch(e.request).then(res => { e.waitUntil(keep(key, res.clone())); return res; });
    e.waitUntil(live.catch(() => {}));
    const saved = () => caches.open(NAME).then(c => c.match(key).then(r => r || c.match(key, { ignoreSearch: true })));
    try {
      const res = await Promise.race([live, new Promise((_, no) => setTimeout(() => no(new Error('slow')), 6000))]);
      if (res.status < 500) return res;
      return (await saved()) || res;
    } catch (err) { return (await saved()) || live; }
  })());
});
