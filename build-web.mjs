// 构建可以部署的网页版，输出在 build/web。引擎和字体都放在一起，页面不请求第三方。
// 用法：node build-web.mjs
import { execFileSync } from "node:child_process";
import { cpSync, existsSync, mkdirSync, readFileSync, realpathSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = dirname(fileURLToPath(import.meta.url));
const flutter = realpathSync(execFileSync("which", ["flutter"], { encoding: "utf8" }).trim());
execFileSync(flutter, ["build", "web", "--release", "--no-web-resources-cdn", "--no-wasm-dry-run"], { cwd: root, stdio: "inherit" });

// 引擎缺字时按这份清单取字体片段，清单跟着 Flutter 版本走。
const engine = join(dirname(flutter), "cache/flutter_web_sdk/lib/ui/src/engine");
const urls = [
  ...readFileSync(join(engine, "font_fallback_data.dart"), "utf8").matchAll(/'([^'\s]+\.(?:woff2|ttf|otf))'/g),
  ...readFileSync(join(engine, "canvaskit/fonts.dart"), "utf8").matchAll(/fontFallbackBaseUrl\}([^'\s]+)'/g),
].map(match => match[1]);
if (urls.length < 100) throw new Error("Font list not found in this Flutter version");

const cache = join(root, ".dart_tool/web-fonts");
const missing = urls.filter(url => !existsSync(join(cache, url)));
async function download() {
  for (let url; (url = missing.pop()); ) {
    const response = await fetch("https://fonts.gstatic.com/s/" + url, { signal: AbortSignal.timeout(60_000) });
    if (!response.ok) throw new Error(`${response.status} ${url}`);
    const bytes = Buffer.from(await response.arrayBuffer());
    mkdirSync(dirname(join(cache, url)), { recursive: true });
    writeFileSync(join(cache, url), bytes);
  }
}
await Promise.all(Array.from({ length: 16 }, download));
// 只复制清单里的，缓存里可能有旧版本的。
for (const url of urls) cpSync(join(cache, url), join(root, "build/web/fonts", url));
console.log(`fonts: ${urls.length}`);
