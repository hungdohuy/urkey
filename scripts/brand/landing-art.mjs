#!/usr/bin/env node
/**
 * Renders the landing page art: docs/ux/assets/landing/*.svg -> apps/web/src/landing/img/*.webp at three times
 * the size shown on the page. The logo is cut from the owner's brand sheet (App Icon, Light) at its own
 * resolution, never redrawn (docs/ux/brand.md §5.2). Needs the project's Playwright Chromium and `cwebp`.
 *   node scripts/brand/landing-art.mjs
 */
import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import path from "node:path";

const root = path.resolve(import.meta.dirname, "../..");
const { chromium } = createRequire(path.join(root, "apps/web/package.json"))("@playwright/test");
const assets = path.join(root, "docs/ux/assets");
/** Shown at 190, 200, 220 and up to 384 CSS px. */
const SIZES = { welcome: 576, sync: 600, kit: 660, sshprompt: 1152 };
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

  for (const [name, size] of Object.entries(SIZES)) {
    const svg = readFileSync(path.join(assets, "landing", `${name}.svg`), "utf8").replace('href="mark.png"', `href="${markUri}"`);
    await page.setViewportSize({ width: size, height: size });
    await page.setContent(`<style>body{margin:0}svg{display:block;width:${size}px;height:${size}px}</style>${svg}`);
    const png = path.join(tmp, `${name}.png`);
    writeFileSync(png, await page.screenshot({ omitBackground: true }));
    execFileSync("cwebp", ["-quiet", "-q", "90", "-alpha_q", "100", "-m", "6", "-sharp_yuv", png, "-o", path.join(root, "apps/web/src/landing/img", `${name}.webp`)]);
  }
} finally {
  await browser.close();
  rmSync(tmp, { recursive: true, force: true });
}
