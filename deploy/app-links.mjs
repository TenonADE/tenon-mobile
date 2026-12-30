import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";

// 只需要公开的发行证书指纹和 Apple Team ID，构建网页不接触签名私钥。
export function writeAppLinks(out, env) {
  const fingerprint = env.TENON_ANDROID_CERT_SHA256?.trim().toUpperCase();
  const team = env.TENON_IOS_TEAM_ID?.trim();
  const app = "ade.tenon.mobile";
  const wellKnown = join(out, ".well-known");
  function save(file, data) {
    mkdirSync(wellKnown, { recursive: true });
    writeFileSync(join(wellKnown, file), JSON.stringify(data) + "\n");
  }
  if (fingerprint) {
    if (!/^(?:[0-9A-F]{2}:){31}[0-9A-F]{2}$/.test(fingerprint)) throw new Error("Invalid TENON_ANDROID_CERT_SHA256");
    save("assetlinks.json", [{
      relation: ["delegate_permission/common.handle_all_urls"],
      target: { namespace: "android_app", package_name: app, sha256_cert_fingerprints: [fingerprint] },
    }]);
  }
  if (team) {
    if (!/^[A-Z0-9]{10}$/.test(team)) throw new Error("Invalid TENON_IOS_TEAM_ID");
    save("apple-app-site-association", { applinks: { apps: [], details: [{ appID: team + "." + app, paths: ["/pair"] }] } });
  }
  if (!fingerprint || !team) console.warn("App links without a release identity will open in the browser.");
}
