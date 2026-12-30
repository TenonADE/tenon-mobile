// 在 Flutter 路由和资源加载之前移除片段，应用只读取一次，不写入浏览器存储。
(() => {
  let invite = null;
  if (location.pathname === "/pair") {
    if (location.href.startsWith("https://app.tenon.fans/pair#")) invite = location.href;
    history.replaceState(null, "", "/");
  }
  globalThis.tenonTakeInvite = () => {
    const value = invite;
    invite = null;
    return value;
  };
})();

{{flutter_js}}
{{flutter_build_config}}

// 中文、表情等字体由 build-web.mjs 放到 fonts/，不从 Google 下载。
_flutter.loader.load({ config: { fontFallbackBaseUrl: "fonts/" } });

addEventListener("flutter-first-frame", async () => {
  document.getElementById("loading").remove();
  // sw.js 只有 build-web.mjs 会生成，开发时没有。
  if (!(await navigator.serviceWorker?.register("sw.js").catch(() => undefined))) return;
  await navigator.serviceWorker.ready;
  // 第一次打开时，引擎和字体在离线缓存就绪前已经下载，补存一份。
  if (!navigator.serviceWorker.controller) await new Promise(done => navigator.serviceWorker.addEventListener("controllerchange", done, { once: true }));
  for (const { name } of performance.getEntriesByType("resource")) if (name.startsWith(document.baseURI)) fetch(name);
}, { once: true });
