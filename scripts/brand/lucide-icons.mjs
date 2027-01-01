#!/usr/bin/env node
// The Lucide icons of the native apps (docs/ux/ui-language.md §1). Reads the icon data of the exact `lucide-react`
// version the web app pins, so web, Mac and iPhone draw the same shapes, and writes them as custom symbol images:
// they follow the text size, tint, dark mode and symbol effects like Apple's own symbols.
//
//   node scripts/brand/lucide-icons.mjs      (macOS, after `pnpm install`)
//
// Writes apps/apple/Shared/Lucide.xcassets, apps/apple/UrkeyLiveActivity/Lucide.xcassets (the few icons of the Live
// Activity) and Lucide's license for the apps and the web app. Add an icon: put its Lucide name in APP (or LIVE), run this, add it to AppIcon.swift.
import { execFileSync } from "node:child_process";
import { copyFileSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "../..");
const PACKAGE = join(ROOT, "apps/web/node_modules/lucide-react");
const APPLE = join(ROOT, "apps/apple");

/** Interface icons, then the built-in item icons (ADR 0026). `name:fill` also fills the outline. */
const APP = [
  "arrow-left", "arrow-right-left", "arrow-up-down", "check", "chevron-down", "chevron-right", "chevrons-up-down", "circle-exclamation-point", "circle-check", "circle-ellipsis", "clipboard-paste",
  "cloud-exclamation-point", "cloud-check", "cloud-off", "copy", "download", "ellipsis", "external-link", "eye", "eye-off", "file-text", "folder",
  "hard-drive", "rotate-ccw-clock", "image", "inbox", "info", "key-round", "laptop", "layers", "lock", "monitor-smartphone", "pencil", "plus", "power", "printer",
  "refresh-cw", "scan-qr-code", "search", "settings", "shield-check", "square-terminal", "star", "star:fill", "tag", "text-cursor-input",
  "timer", "trash", "triangle-exclamation-point", "upload", "user-round", "wand-sparkles", "x",
  "book-open", "briefcase", "briefcase-medical", "car", "cloud", "credit-card", "gamepad-2", "globe", "graduation-cap", "heart", "house",
  "landmark", "mail", "eighth-notes", "plane", "server", "shopping-bag", "shopping-cart", "tv-minimal-play", "users", "wifi",
];
const LIVE = ["check", "circle-check", "copy", "x"];

const { version } = JSON.parse(readFileSync(join(PACKAGE, "package.json"), "utf8"));
const pinned = JSON.parse(readFileSync(join(ROOT, "apps/web/package.json"), "utf8")).dependencies["lucide-react"];
if (version !== pinned) throw new Error(`lucide-react ${version} is installed, apps/web pins ${pinned}: run pnpm install`);

async function load(entry) {
  const [name, fill] = entry.split(":");
  const { __iconData: data } = await import(pathToFileURL(join(PACKAGE, `dist/esm/icons/${name}.mjs`)));
  if (data?.name !== name || data.size !== 24) throw new Error(`${name}: not a 24 px Lucide icon, or an old name of one`);
  const shapes = data.node.map(([tag, { key: _, ...attributes }]) => ({
    tag,
    attributes: Object.fromEntries(Object.entries(attributes).map(([k, v]) => [k, String(v)])),
  }));
  return { name: fill ? `${name}-fill` : name, fill: Boolean(fill), shapes };
}

const INFO = { author: "xcode", version: 1 };
const json = (path, value) => writeFileSync(path, `${JSON.stringify(value, null, 2)}\n`);

for (const [catalog, entries] of [["Shared/Lucide.xcassets", APP], ["UrkeyLiveActivity/Lucide.xcassets", LIVE]]) {
  const dir = join(APPLE, catalog);
  mkdirSync(dir, { recursive: true });
  for (const old of readdirSync(dir)) if (old.endsWith(".symbolset")) rmSync(join(dir, old), { recursive: true });
  json(join(dir, "Contents.json"), { info: INFO });
  writeFileSync(join(dir, "LUCIDE_VERSION"), `${version}\n`); // apps/web/src/ui/icons.test.ts compares it with the pin
  const icons = await Promise.all(entries.map(load));
  const drawn = JSON.parse(
    execFileSync("swift", [join(ROOT, "scripts/brand/lucide-symbol.swift")], { input: JSON.stringify(icons), maxBuffer: 64 << 20 }).toString(),
  );
  for (const { name } of icons) {
    const set = join(dir, `lucide-${name}.symbolset`);
    mkdirSync(set);
    json(join(set, "Contents.json"), { info: INFO, symbols: [{ filename: `${name}.svg`, idiom: "universal" }] });
    writeFileSync(join(set, `${name}.svg`), drawn[name]);
  }
  process.stdout.write(`${catalog}: ${icons.length} icons of Lucide ${version}\n`);
}
for (const copy of ["apps/apple/Shared/Lucide-LICENSE.txt", "apps/web/public/lucide-license.txt"]) copyFileSync(join(PACKAGE, "LICENSE"), join(ROOT, copy));
