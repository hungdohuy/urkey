#!/usr/bin/env node
/**
 * Renders the vector art of docs/ux/assets/vector/ for the Mac and iPhone apps (every Illustration*.imageset, also the
 * two in the AutoFill extension) and, for four of them, the landing page (WebP in apps/web/src/landing/img, three
 * times the size shown). The logo is cut from the owner's brand sheet (App Icon, Light) at its own resolution, never
 * redrawn (docs/ux/brand.md §5.2). Needs the project's Playwright Chromium and `cwebp`.
 *   node scripts/brand/vector-art.mjs
 */
import { execFileSync } from "node:child_process";
import { copyFileSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import path from "node:path";

const root = path.resolve(import.meta.dirname, "../..");
const { chromium } = createRequire(path.join(root, "apps/web/package.json"))("@playwright/test");
const assets = path.join(root, "docs/ux/assets");
/** Landing page: shown at 190, 200, 220 and up to 384 CSS px. */
const WEB_SIZES = { welcome: 576, sync: 600, kit: 660, sshprompt: 1152 };
/** Apps: full pictures are at most 168 pt and small ones 96 pt, 20 % more with larger text, shown at up to 3x. */
const FULL = 640;
const SPOT = 384;
const APP = {
  welcome: [FULL, "Welcome", "EmptyVault"],
  sync: [FULL, "Sync"],
  kit: [FULL, "Kit"],
  sshprompt: [FULL, "SSHPrompt"],
  offline: [FULL, "Offline"],
  "device-removed": [FULL, "DeviceRemoved"],
  update: [FULL, "Update"],
  "all-clear": [FULL, "AllClear"],
  conflict: [FULL, "Conflict"],
  wait: [FULL, "Wait"],
  "search-start": [FULL, "SearchStart"],
  "autofill-empty": [FULL, "AutofillEmpty"],
  "select-item": [FULL, "SelectItem"],
  "no-results": [FULL, "NoResults"],
  locked: [FULL, "Locked"],
  generate: [FULL, "Generate"],
  import: [FULL, "Import"],
  create: [FULL, "Create"],
  recovery: [FULL, "Recovery"],
  "no-events": [SPOT, "NoEvents"],
  "no-ssh-keys": [SPOT, "NoSSHKeys"],
  "no-key-imported": [SPOT, "NoKeyImported"],
  "menubar-empty": [SPOT, "MenubarEmpty"],
  "single-device": [SPOT, "SingleDevice"],
  "type-login": [SPOT, "TypeLogin"],
  "type-note": [SPOT, "TypeNote"],
  "type-ssh": [SPOT, "TypeSSH"],
  "biometric-on": [SPOT, "BiometricOn"],
};
const CATALOGS = ["apps/apple/Urkey/Assets.xcassets", "apps/apple/UrkeyAutoFill/Assets.xcassets"];
const uri = (type, data) => `data:${type};base64,${data.toString("base64")}`;

const tmp = mkdtempSync(path.join(tmpdir(), "urkey-art-"));
const browser = await chromium.launch();
try {
  const page = await browser.newPage();
  // The mark on its near-white square: turn the white into transparency, so it sits on any pale badge.
  const mark = await page.evaluate(async (src) => {
    const img = new Image();
    img.src = src;
    await img.decode();
    const c = new OffscreenCanvas(218, 236);
    const g = c.getContext("2d");
    g.drawImage(img, 735, 519, 218, 236, 0, 0, 218, 236);
    const d = g.getImageData(0, 0, 218, 236);
    for (let i = 0; i < d.data.length; i += 4) {
      const a = Math.min(1, Math.max(0, (226 - Math.min(d.data[i], d.data[i + 1], d.data[i + 2])) / 186));
      for (let k = 0; k < 3; k++) d.data[i + k] = a === 0 ? 0 : (d.data[i + k] - (1 - a) * 246) / a;
      d.data[i + 3] = a * 255;
    }
    g.putImageData(d, 0, 0);
    return [...new Uint8Array(await (await c.convertToBlob({ type: "image/png" })).arrayBuffer())];
  }, uri("image/png", readFileSync(path.join(assets, "brand-sheet.png"))));
  const markUri = uri("image/png", Buffer.from(mark));

  for (const [name, [appSize, ...sets]] of Object.entries(APP)) {
    const svg = readFileSync(path.join(assets, "vector", `${name}.svg`), "utf8").replace('href="mark.png"', `href="${markUri}"`);
    const png = path.join(tmp, `${name}.png`);
    const render = async (px) => {
      await page.setViewportSize({ width: px, height: px });
      await page.setContent(`<style>body{margin:0}svg{display:block;width:${px}px;height:${px}px}</style>${svg}`);
      writeFileSync(png, await page.screenshot({ omitBackground: true }));
    };
    await render(appSize);
    for (const set of sets) {
      for (const catalog of CATALOGS) {
        const dir = path.join(root, catalog, `Illustration${set}.imageset`);
        if (existsSync(dir)) copyFileSync(png, path.join(dir, "illustration.png"));
      }
    }
    if (!WEB_SIZES[name]) continue;
    await render(WEB_SIZES[name]);
    execFileSync("cwebp", ["-quiet", "-q", "90", "-alpha_q", "100", "-m", "6", "-sharp_yuv", png, "-o", path.join(root, "apps/web/src/landing/img", `${name}.webp`)]);
  }
} finally {
  await browser.close();
  rmSync(tmp, { recursive: true, force: true });
}
