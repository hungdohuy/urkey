// Converts the UrKey illustrations the landing page uses (docs/ux/brand.md §5) from the Apple asset catalogue to
// WebP in apps/web/src/landing/img. Uses the Chromium of Playwright, so no image tool is needed.
//   node scripts/brand/web-illustrations.mjs
import { readFileSync, readdirSync, writeFileSync, mkdirSync } from "node:fs";
import { createRequire } from "node:module";
import { join } from "node:path";

const root = join(import.meta.dirname, "../..");
const { chromium } = createRequire(join(root, "apps/web/package.json"))("@playwright/test");
const catalog = join(root, "apps/apple/Urkey/Assets.xcassets");
const out = join(root, "apps/web/src/landing/img");
const pictures = ["Welcome", "Kit", "Sync", "SSHPrompt"];

mkdirSync(out, { recursive: true });
const browser = await chromium.launch();
const page = await browser.newPage();
for (const name of pictures) {
  const dir = join(catalog, `Illustration${name}.imageset`);
  const png = readFileSync(join(dir, readdirSync(dir).find((f) => f.endsWith(".png"))));
  const webp = await page.evaluate(async (src) => {
    const image = new Image();
    image.src = src;
    await image.decode();
    const canvas = document.createElement("canvas");
    canvas.width = image.naturalWidth;
    canvas.height = image.naturalHeight;
    canvas.getContext("2d").drawImage(image, 0, 0);
    return canvas.toDataURL("image/webp", 0.86).split(",")[1];
  }, `data:image/png;base64,${png.toString("base64")}`);
  const file = join(out, `${name.toLowerCase()}.webp`);
  writeFileSync(file, Buffer.from(webp, "base64"));
  console.log(file.slice(root.length + 1), Buffer.from(webp, "base64").length);
}
await browser.close();
