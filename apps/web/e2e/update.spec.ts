/**
 * New releases (R-SEC-12): the landing page takes them by itself; a browser that holds a vault asks first.
 * Serves the production build from a small server of its own, so a second release can appear.
 */
import { createServer, type Server } from "node:http";
import { readFileSync } from "node:fs";
import type { AddressInfo } from "node:net";
import { extname, join } from "node:path";
import { expect, test, type Page } from "@playwright/test";

const DIST = join(import.meta.dirname, "../.cloudflare/output/v1/workers/default/assets");
const TYPES: Record<string, string> = { ".js": "text/javascript", ".css": "text/css", ".html": "text/html", ".wasm": "application/wasm", ".json": "application/json", ".webp": "image/webp", ".png": "image/png" };
const NEXT = "2".repeat(64);

test.skip(process.env["URKEY_E2E_APP_URL"] !== undefined, "needs the local build");

let server: Server;
let origin: string;
let next: boolean;
/** What one file of the new release gets instead of its contents, as in a half-finished deployment. */
let broken: "page" | "404" | null;

test.beforeEach(async () => {
  next = false;
  broken = null;
  const first = (JSON.parse(readFileSync(join(DIST, "release.json"), "utf8")) as { hash: string }).hash;
  server = createServer((req, res) => {
    const path = new URL(req.url ?? "/", "http://localhost").pathname;
    let file = path === "/" ? "/index.html" : path;
    if (next && broken !== null && file.endsWith(".css")) file = broken === "page" ? "/index.html" : "/missing";
    try {
      let body: Buffer | string = readFileSync(join(DIST, file));
      if (next && (file === "/sw.js" || file === "/release.json")) body = body.toString().replaceAll(first, NEXT);
      res.writeHead(200, { "content-type": TYPES[extname(file)] ?? "application/octet-stream", "cache-control": "no-cache" }).end(body);
    } catch {
      res.writeHead(404).end();
    }
  });
  await new Promise<void>((done) => server.listen(0, "localhost", done));
  origin = `http://localhost:${String((server.address() as AddressInfo).port)}`;
});

test.afterEach(async () => {
  server.closeAllConnections();
  await new Promise((done) => server.close(done));
});

/** The release that controls the page, as its service worker reports it. */
const running = (page: Page) =>
  page.evaluate(
    () =>
      new Promise<string>((resolve) => {
        const controller = navigator.serviceWorker.controller;
        if (controller === null) return resolve("none");
        navigator.serviceWorker.addEventListener("message", (e: MessageEvent<{ release: string }>) => resolve(e.data.release), { once: true });
        controller.postMessage("release");
      }),
  );

/**
 * The landing page has moved to the new release. It reads the page only: a message to the old worker in the moment of the
 * switch can make Chromium keep it (register.ts).
 */
async function tookNext(page: Page) {
  await expect(page.getByTestId("web-release-hash")).toHaveText(NEXT);
  expect(await running(page)).toBe(NEXT);
}

const waiting = (page: Page) => page.evaluate(async () => (await navigator.serviceWorker.getRegistration())?.waiting != null);

async function openLanding(page: Page) {
  await page.goto(origin);
  await expect(page.getByRole("heading", { name: "Open your vault", exact: true })).toBeVisible();
  await expect.poll(() => running(page)).toMatch(/^[0-9a-f]{64}$/);
  expect(await running(page)).not.toBe(NEXT);
}

/** Stores the public account record a vault leaves behind; enough for the app to show the lock screen. */
const addVault = (page: Page) =>
  page.evaluate(
    () =>
      new Promise<void>((resolve, reject) => {
        const open = indexedDB.open("urkey", 1);
        open.onerror = () => reject(new Error("no database"));
        // The homepage does not make it: only opening the vault does (core/idb.ts).
        open.onupgradeneeded = () => {
          open.result.createObjectStore("kv");
          open.result.createObjectStore("keys");
        };
        open.onsuccess = () => {
          const tx = open.result.transaction("kv", "readwrite");
          tx.objectStore("kv").put({ email: "alice@example.test", accountId: "A".repeat(22), deviceId: "A".repeat(22), deviceName: "Test" }, "config");
          tx.oncomplete = () => resolve();
        };
      }),
  );

test("the landing page moves to a new release without a click", async ({ page }) => {
  await openLanding(page);
  next = true;
  await page.reload();
  await tookNext(page);
  await expect(page.getByRole("heading", { name: "Open your vault", exact: true })).toBeVisible();
  await expect(page.getByTestId("web-release-hash")).toHaveText(NEXT);
  await expect(page.getByRole("button", { name: "Update now" })).toHaveCount(0);
});

test("a landing page that stays open moves to a new release by itself, with all its files", async ({ page }) => {
  await page.clock.install();
  await openLanding(page);
  const release = JSON.parse(readFileSync(join(DIST, "release.json"), "utf8")) as { files: string[] };
  next = true;
  await page.clock.runFor(61_000);
  await tookNext(page);
  // One cache is left, the new release's, with every file of the page.
  await expect.poll(() => page.evaluate(() => caches.keys())).toEqual([`urkey-${NEXT}`]);
  const cached = await page.evaluate(async (name) => (await (await caches.open(name)).keys()).map((r) => new URL(r.url).pathname), `urkey-${NEXT}`);
  expect(cached.sort()).toEqual(release.files.map((f) => (f === "index.html" ? "/" : `/${f}`)).sort());
});

test("a form is not interrupted; the release is taken on the way back", async ({ page }) => {
  await openLanding(page);
  await page.getByRole("button", { name: "Sign in on this device" }).click();
  await page.getByLabel("Email").fill("alice@example.test");
  next = true;
  await page.evaluate(async () => {
    await (await navigator.serviceWorker.ready).update();
  });
  await expect.poll(() => waiting(page)).toBe(true);
  await page.waitForTimeout(1000);
  await expect(page.getByLabel("Email")).toHaveValue("alice@example.test");
  await expect(page.getByRole("button", { name: "Update now" })).toHaveCount(0);
  await page.getByRole("button", { name: "Back" }).click();
  await tookNext(page);
});

test("a browser with a vault asks first, even if a landing page is still open", async ({ page }) => {
  await openLanding(page);
  await addVault(page); // as another tab would
  next = true;
  await page.evaluate(async () => {
    await (await navigator.serviceWorker.ready).update();
  });
  await expect.poll(() => waiting(page)).toBe(true);
  await page.waitForTimeout(1000);
  expect(await running(page)).not.toBe(NEXT);

  await page.reload();
  await page.getByRole("button", { name: "Sign in on this device" }).click();
  await expect(page.getByRole("button", { name: "Unlock" })).toBeVisible();
  await expect(page.getByRole("button", { name: "Update now" })).toBeVisible();
  await page.waitForTimeout(1000);
  expect(await running(page)).not.toBe(NEXT);
  const reloaded = page.waitForEvent("load");
  await page.getByRole("button", { name: "Update now" }).click();
  await reloaded;
  expect(await running(page)).toBe(NEXT);
});

for (const answer of ["page", "404"] as const) {
  test(`a half-deployed release is not installed (missing file answers ${answer}), and is taken once it is complete`, async ({ page }) => {
    await openLanding(page);
    next = true;
    broken = answer;
    const failed = await page.evaluate(
      () =>
        new Promise<string>((resolve) => {
          void navigator.serviceWorker.ready.then((reg) => {
            reg.addEventListener("updatefound", () => {
              const worker = reg.installing;
              worker?.addEventListener("statechange", () => resolve(worker.state));
            });
            void reg.update().catch(() => undefined);
          });
        }),
    );
    expect(failed).toBe("redundant");
    await page.reload();
    await expect(page.getByRole("heading", { name: "Open your vault", exact: true })).toBeVisible();
    expect(await running(page)).toMatch(/^[0-9a-f]{64}$/);
    expect(await running(page)).not.toBe(NEXT);

    broken = null;
    await page.reload();
    await tookNext(page);
    await expect(page.getByRole("heading", { name: "Open your vault", exact: true })).toBeVisible();
  });
}
