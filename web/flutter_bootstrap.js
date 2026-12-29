{{flutter_js}}
{{flutter_build_config}}

// 中文、表情等字体由 build-web.mjs 放到 fonts/，不从 Google 下载。
_flutter.loader.load({ config: { fontFallbackBaseUrl: "fonts/" } });
