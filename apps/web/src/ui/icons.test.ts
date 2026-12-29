import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

const web = process.cwd();
const read = (path: string) => readFileSync(join(web, path), "utf8");

/** docs/ux/ui-language.md §1: one drawing per meaning, the same on every platform, and Lucide's licence with every copy. */
describe("icons", () => {
  it("app screens take icons from ui/icons, not from lucide-react", () => {
    const files = ["src/vault", "src/screens", "src/ui"].flatMap((dir) => readdirSync(join(web, dir)).filter((f) => f.endsWith(".tsx")).map((f) => `${dir}/${f}`));
    expect(files.filter((f) => read(f).includes('from "lucide-react"'))).toEqual([]);
  });

  it("the native symbols come from the pinned Lucide version (run scripts/brand/lucide-icons.mjs after an upgrade)", () => {
    const pinned = (JSON.parse(read("package.json")) as { dependencies: Record<string, string> }).dependencies["lucide-react"];
    for (const catalog of ["Shared", "UrkeyLiveActivity"]) expect(read(`../apple/${catalog}/Lucide.xcassets/LUCIDE_VERSION`).trim()).toBe(pinned);
  });

  it("Lucide's licence ships with the web app and the native apps", () => {
    const license = read("node_modules/lucide-react/LICENSE");
    expect(read("public/lucide-license.txt")).toBe(license);
    expect(read("../apple/Shared/Lucide-LICENSE.txt")).toBe(license);
  });
});
