// 离线缓存：打开时先用本地的，新版本在后台下载完，下次打开生效。
// VERSION 和 FILES 由 build-web.mjs 填写。
const VERSION = "__VERSION__";
const FILES = __FILES__;
const app = "app-" + VERSION;
// 字体的网址带版本号，更新时不用重新下载。
const fonts = "fonts";

self.addEventListener("install", event => event.waitUntil((async () => {
  const cache = await caches.open(app);
  // 引擎有几个版本，只更新这个浏览器用过的。
  const old = (await caches.keys()).filter(name => name.startsWith("app-") && name !== app);
  const used = (await Promise.all(old.map(async name => (await (await caches.open(name)).keys()).map(request => request.url)))).flat()
    .filter(url => url.includes("/canvaskit/"));
  await cache.addAll([...FILES, ...new Set(used)].map(url => new Request(url, { cache: "no-cache" })));
  await self.skipWaiting();
})()));

self.addEventListener("activate", event => event.waitUntil((async () => {
  for (const name of await caches.keys()) if (name.startsWith("app-") && name !== app) await caches.delete(name);
  await self.clients.claim();
})()));

self.addEventListener("fetch", event => {
  const { request } = event;
  const url = new URL(request.url);
  if (request.method !== "GET" || url.origin !== location.origin) return;
  event.respondWith((async () => {
    const cache = await caches.open(url.pathname.includes("/fonts/noto") || url.pathname.includes("/fonts/roboto") ? fonts : app);
    const key = request.mode === "navigate" ? "./" : request;
    const saved = await cache.match(key);
    if (saved) return saved;
    const response = await fetch(request);
    if (response.ok) event.waitUntil(cache.put(key, response.clone()));
    return response;
  })());
});
