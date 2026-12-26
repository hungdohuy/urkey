#!/usr/bin/env node
/**
 * Renders the window background of the Mac download: scripts/release/dmg/background.svg -> background.tiff (1x and 2x in
 * one file, so it is sharp on every display). Needs the project's Playwright Chromium and macOS `tiffutil`.
 *   node scripts/brand/dmg-background.mjs
 */
import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import path from "node:path";

const root = path.resolve(import.meta.dirname, "../..");
const { chromium } = createRequire(path.join(root, "apps/web/package.json"))("@playwright/test");
const dir = path.join(root, "scripts/release/dmg");
const svg = readFileSync(path.join(dir, "background.svg"), "utf8");
const tmp = mkdtempSync(path.join(tmpdir(), "urkey-dmg-art-"));
const browser = await chromium.launch();
try {
  const files = [];
  for (const scale of [1, 2]) {
    const page = await browser.newPage({ viewport: { width: 720, height: 520 }, deviceScaleFactor: scale });
    await page.setContent(`<style>body{margin:0}svg{display:block}</style>${svg}`);
    const file = path.join(tmp, `${scale}.png`);
    await page.screenshot({ path: file });
    // Finder sizes the picture by its resolution: 72 dpi is one pixel a point.
    const tiff = path.join(tmp, `${scale}.tiff`);
    const dpi = String(72 * scale);
    execFileSync("sips", ["-s", "format", "tiff", "-s", "dpiWidth", dpi, "-s", "dpiHeight", dpi, file, "--out", tiff], { stdio: "ignore" });
    files.push(tiff);
  }
  execFileSync("tiffutil", ["-cat", ...files, "-out", path.join(dir, "background.tiff")], { stdio: "ignore" });
} finally {
  await browser.close();
  rmSync(tmp, { recursive: true });
}
