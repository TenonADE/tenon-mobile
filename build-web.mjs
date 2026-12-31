// 构建可以部署的网页版，输出在 build/web。引擎和字体都从本站加载。
// 用法：node build-web.mjs
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { cpSync, existsSync, mkdirSync, readdirSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { brotliCompressSync } from "node:zlib";
import { writeAppLinks } from "./deploy/app-links.mjs";

const root = dirname(fileURLToPath(import.meta.url));
const out = join(root, "build/web");
const flutter = realpathSync(execFileSync("which", ["flutter"], { encoding: "utf8" }).trim());
// 上次构建留下的文件不会自动清掉。
rmSync(out, { recursive: true, force: true });
execFileSync(flutter, ["build", "web", "--release", "--no-web-resources-cdn", "--no-wasm-dry-run", "--csp"], { cwd: root, stdio: "inherit" });
writeAppLinks(out, process.env);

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
for (const url of urls) cpSync(join(cache, url), join(out, "fonts", url));

// Safari 不能自己识别二维码，用 mobile_scanner 指定的同一版 zxing-wasm。插件升级后要核对新文件再改哈希。
const packages = JSON.parse(readFileSync(join(root, ".dart_tool/package_config.json"), "utf8")).packages;
const scanner = fileURLToPath(packages.find(({ name }) => name === "mobile_scanner").rootUri);
const [, zxing] = /zxingWasmVersion = '([^']+)'/.exec(readFileSync(join(scanner, "lib/src/web/web_library_versions.dart"), "utf8"));
async function library(path, sha256) {
  const file = join(root, ".dart_tool", "zxing-" + sha256);
  if (!existsSync(file)) {
    const response = await fetch(`https://cdn.jsdelivr.net/npm/zxing-wasm@${zxing}/dist/${path}`, { signal: AbortSignal.timeout(60_000) });
    if (!response.ok) throw new Error(`${response.status} ${path}`);
    writeFileSync(file, Buffer.from(await response.arrayBuffer()));
  }
  const bytes = readFileSync(file);
  if (createHash("sha256").update(bytes).digest("hex") !== sha256) { rmSync(file); throw new Error(`zxing-wasm ${zxing} ${path} does not match its hash`); }
  return bytes;
}
mkdirSync(join(out, "scan"));
writeFileSync(join(out, "scan/reader.js"), await library("iife/reader/index.js", "7eae17ea3809796ea13b63d175a404dcea1e2f737697e90656fb374b16583758")
  + '\nZXingWASM.prepareZXingModule({ overrides: { locateFile: file => new URL("scan/" + file, document.baseURI).href } });\n');
writeFileSync(join(out, "scan/zxing_reader.wasm"), await library("reader/zxing_reader.wasm", "8451d7fe72f3d8e9ced56c7b6805e8bab88a0c218bfcd25c47c0a999e8188f3d"));

// 内置面板的 iframe 会继承这里的限制。外层放行各自的脚本，面板内再由自己的 CSP 限制。
const scripts = ["usage", "requests", "files", "git", "terminal"].map(name =>
  /script-src ('sha256-[^']+')/.exec(readFileSync(join(root, "assets", name + ".html"), "utf8"))[1]);
const policy = [
  "default-src 'none'", `script-src 'self' 'wasm-unsafe-eval' ${scripts.join(" ")}`, "style-src 'self' 'unsafe-inline'", "img-src 'self' data: blob: https: http:",
  "font-src 'self' data:", "media-src blob:", "worker-src 'self'", "manifest-src 'self'", "frame-src 'self' https://sandbox.tenon.fans",
  "connect-src 'self' data: blob: ws://localhost:* ws://127.0.0.1:* wss: https://feedback.tenon.fans https://models.dev/api.json", "base-uri 'self'", "form-action 'none'",
].join("; ");
const index = readFileSync(join(out, "index.html"), "utf8");
writeFileSync(join(out, "index.html"), index.replace('<meta charset="UTF-8">', `$&\n  <meta http-equiv="Content-Security-Policy" content="${policy}">`));

// 已停用的空脚本和只供调试的文件不部署。
const files = readdirSync(out, { recursive: true, withFileTypes: true }).filter(entry => entry.isFile())
  .map(entry => join(entry.parentPath, entry.name).slice(out.length + 1)).filter(path => {
    const unused = ["flutter_service_worker.js", ".last_build_id"].includes(path) || /\.(symbols|map)$/.test(path);
    if (unused) rmSync(join(out, path));
    return !unused;
  }).sort();
const version = createHash("sha256");
for (const path of files) version.update(path).update(readFileSync(join(out, path)));
// 引擎、字体、扫码库和头像用到才下载，其余一次存好。
const core = files.filter(path => !/^(canvaskit|scan|fonts\/(noto|roboto)|assets\/assets\/domo\/)/.test(path) && !["index.html", "assets/NOTICES"].includes(path));
const worker = readFileSync(join(root, "service-worker.js"), "utf8");
writeFileSync(join(out, "sw.js"), worker.replace("__VERSION__", version.digest("hex").slice(0, 16)).replace("__FILES__", JSON.stringify(["./", ...core])));
// 引擎和程序较大，预先压到最小，由 Caddy 直接发送。
for (const path of files) if (/\.(wasm|js)$/.test(path)) writeFileSync(join(out, path + ".br"), brotliCompressSync(readFileSync(join(out, path))));
console.log(`fonts: ${urls.length}, precached: ${core.length + 1}`);
