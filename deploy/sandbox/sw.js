// 仅控制 /__a/。每次从打开着的加载页取数据，SW 被回收后无需恢复会话。
const host = "https://app.tenon.fans";
const headers = {
  "Content-Security-Policy": "default-src 'none'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; " +
    "img-src 'self' data: blob:; font-src 'self' data:; media-src 'self' data: blob:; connect-src 'self'; " +
    "worker-src 'none'; form-action 'none'; base-uri 'self'; frame-ancestors 'self' " + host,
  "Cache-Control": "no-store",
  "X-Content-Type-Options": "nosniff",
  "Referrer-Policy": "no-referrer",
};

self.addEventListener("install", event => event.waitUntil(self.skipWaiting()));
self.addEventListener("activate", event => event.waitUntil(self.clients.claim()));
self.addEventListener("fetch", event => event.respondWith(serve(event).catch(() => missing())));

function missing(status = 404) {
  return new Response(null, { status, headers });
}

async function serve({ request, clientId }) {
  const url = new URL(request.url);
  const match = /^\/__a\/([a-f0-9]{32})\/(.+)$/.exec(url.pathname);
  if (request.method !== "GET" || url.origin !== self.location.origin || !match) return missing();
  const [, openId, raw] = match;
  const parts = raw.split("/").map(decodeURIComponent);
  if (parts.some(p => !p || p === "." || p === ".." || /[\\/:\x00-\x1f]/.test(p))) return missing();
  if (clientId) {
    const source = await self.clients.get(clientId);
    if (!source || !new URL(source.url).pathname.startsWith("/__a/" + openId + "/")) return missing(403);
  }
  const clients = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
  const loaders = clients.filter(client => {
    const page = new URL(client.url);
    return page.origin === self.location.origin && page.pathname === "/" && page.searchParams.get("host") === host;
  });
  if (!loaders.length) return missing();

  // 首次导航还没有 clientId。先找出本次打开的加载页，不向其他页面透露路径和 openId。
  const ports = [];
  let timeout;
  try {
    const result = await new Promise(resolve => {
      timeout = setTimeout(() => resolve(null), 60000);
      let remaining = loaders.length;
      for (const loader of loaders) {
        const { port1, port2 } = new MessageChannel();
        ports.push(port1);
        port1.onmessage = ({ data }) => {
          if (data?.type !== "loader:id" || data.openId !== openId) {
            port1.close();
            if (--remaining === 0) resolve(null);
            return;
          }
          port1.onmessage = event => resolve(event.data);
          port1.postMessage({ type: "sw:file", openId, path: parts.join("/"), navigation: request.mode === "navigate" });
        };
        loader.postMessage({ type: "sw:probe" }, [port2]);
      }
    });
    if (!result?.ok || !(result.body instanceof ArrayBuffer)) return missing(result?.status === 403 ? 403 : 404);
    return new Response(result.body, { headers: { ...headers, "Content-Type": result.contentType } });
  } finally {
    clearTimeout(timeout);
    for (const port of ports) port.close();
  }
}
