/* urkey service worker (R-SEC-12, R-ACC-4).
 * Pins the installed release: every file of this release is precached and served cache-first, so
 * a changed bundle on the server is not used until the user approves the update. API requests
 * (other origin) are never touched. Template: the build replaces the two placeholders.
 * A release installs only if every file matches the hash it was built with, so a half-deployed or
 * altered one is never pinned: the browser keeps what it has and tries again on a later visit.
 */
const RELEASE = "__RELEASE_HASH__";
const FILES = __FILES__; // [path, SHA-256 of the contents]
const CACHE = `urkey-${RELEASE}`;

async function verified([path, expected]) {
  const response = await fetch(path, { cache: "no-store" });
  if (!response.ok) throw new Error("release file missing");
  const digest = await crypto.subtle.digest("SHA-256", await response.clone().arrayBuffer());
  const actual = Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
  if (actual !== expected) throw new Error("release file does not match its hash");
  return [path, response];
}

async function install() {
  // Nothing is stored before every file has passed: this cache may already hold the running release.
  const files = await Promise.all(FILES.map(verified));
  const cache = await caches.open(CACHE);
  await Promise.all(files.map(([path, response]) => cache.put(path, response)));
}

self.addEventListener("install", (event) => {
  // No skipWaiting(): a new release waits until it is activated by a message (see register.ts).
  event.waitUntil(install());
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) => Promise.all(keys.filter((k) => k.startsWith("urkey-") && k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim()),
  );
});

self.addEventListener("message", (event) => {
  if (event.data === "activate-update") self.skipWaiting();
  if (event.data === "release" && event.source) event.source.postMessage({ release: RELEASE });
});

self.addEventListener("fetch", (event) => {
  const url = new URL(event.request.url);
  if (event.request.method !== "GET" || url.origin !== self.location.origin) return;
  if (url.pathname === "/release.json" || url.pathname === "/sw.js") return; // always fresh
  const key = event.request.mode === "navigate" ? "/" : event.request;
  // ignoreVary: cached responses carry Vary headers; the cache only holds this release's files.
  event.respondWith(caches.open(CACHE).then(async (cache) => (await cache.match(key, { ignoreVary: true })) ?? fetch(event.request)));
});
