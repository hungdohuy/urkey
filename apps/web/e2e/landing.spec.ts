/** The landing page as served in production (ux/screens.md §3.1, §8): accessible, no overflow, nothing from other origins. */
import { readFileSync } from "node:fs";
import AxeBuilder from "@axe-core/playwright";
import { expect, test } from "@playwright/test";

test("a missing file is a 404, never the page", async ({ request }) => {
  for (const path of ["/assets/missing.js", "/assets/missing.css", "/missing"]) expect((await request.get(path)).status(), path).toBe(404);
  expect((await request.get("/")).status()).toBe(200);
});

test("the installer and the page for AI agents are served as they are in the source", async ({ request }) => {
  for (const file of ["install.sh", "agent-install.md"]) {
    const got = await request.get(`/${file}`);
    expect(got.status(), file).toBe(200);
    expect(await got.text(), file).toBe(readFileSync(`public/${file}`, "utf8"));
  }
});

for (const colorScheme of ["light", "dark"] as const) {
  test(`landing page, ${colorScheme}: accessible at every width, own origin only`, async ({ browser, baseURL }) => {
    const context = await browser.newContext({ colorScheme, reducedMotion: "reduce", ...(baseURL === undefined ? {} : { baseURL }) });
    const page = await context.newPage();
    const errors: string[] = [];
    const hosts = new Set<string>();
    page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
    page.on("request", (r) => /^https?:/.test(r.url()) && hosts.add(new URL(r.url()).host));
    let workers = 0;
    page.on("worker", () => workers++);
    await page.goto("/");
    await expect(page.getByRole("button", { name: "Use a Recovery Key" })).toBeVisible();
    for (const width of [1280, 1024, 768]) {
      await page.setViewportSize({ width, height: 800 });
      expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth), `overflow at ${String(width)}`).toBeLessThanOrEqual(0);
      const axe = await new AxeBuilder({ page }).analyze();
      expect(axe.violations.map((v) => `${String(width)} ${v.id}`)).toEqual([]);
    }
    // The other guides: the commands scroll inside their box.
    for (const name of ["Cloudflare", "Docker", "This Mac only"]) {
      await page.getByRole("tab", { name }).click();
      expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth), `overflow in ${name}`).toBeLessThanOrEqual(0);
      expect((await new AxeBuilder({ page }).include("#guides").analyze()).violations.map((v) => `${name} ${v.id}`)).toEqual([]);
    }
    await page.getByRole("button", { name: "Open menu" }).click();
    await page.getByRole("navigation", { name: "Main" }).getByRole("link", { name: "Recovery" }).click();
    await expect(page.getByRole("heading", { name: /lost phone/ })).toBeInViewport();
    // Information only: up to here nothing of the vault ran, and the API (its own host) was not asked.
    expect(workers).toBe(0);
    expect([...hosts]).toEqual([new URL(page.url()).host]);
    await page.getByRole("button", { name: "Sign in", exact: true }).last().click();
    await expect(page.getByLabel("Secret Key", { exact: true })).toBeVisible();
    await expect.poll(() => page.evaluate(() => window.scrollY)).toBe(0);
    expect(errors).toEqual([]);
    expect(workers).toBe(1);
    await page.goBack();
    await expect(page.getByRole("heading", { name: "Open your vault", exact: true })).toBeVisible();
    await context.close();
  });
}

test("motion: off screen, paused or reduced, nothing keeps moving", async ({ browser, baseURL }) => {
  const running = () => document.getAnimations().filter((a) => a.playState === "running" && a.timeline instanceof DocumentTimeline).length;
  for (const reducedMotion of ["no-preference", "reduce"] as const) {
    const context = await browser.newContext({ reducedMotion, ...(baseURL === undefined ? {} : { baseURL }) });
    const page = await context.newPage();
    await page.goto("/");
    const ssh = page.getByRole("img", { name: /Allow SSH signing/ });
    await expect(ssh).not.toHaveAttribute("data-live");
    await ssh.scrollIntoViewIfNeeded();
    await expect(ssh).toHaveAttribute("data-live", "true");
    const pause = page.getByRole("button", { name: "Pause animations" });
    if (reducedMotion === "reduce") await expect(pause).toBeHidden();
    else {
      expect(await page.evaluate(running)).toBeGreaterThan(0);
      await pause.click();
    }
    await expect.poll(() => page.evaluate(running)).toBe(0);
    await context.close();
  }
});

for (const colorScheme of ["light", "dark"] as const) {
  test(`phone, ${colorScheme}: short, swipes, sheets close with Back, accessible`, async ({ browser, baseURL }) => {
    test.setTimeout(60_000);
    const context = await browser.newContext({ colorScheme, isMobile: true, hasTouch: true, viewport: { width: 390, height: 844 }, reducedMotion: "reduce", ...(baseURL === undefined ? {} : { baseURL }) });
    const page = await context.newPage();
    const errors: string[] = [];
    page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
    const axe = async (where: string) => expect((await new AxeBuilder({ page }).analyze()).violations.map((v) => `${where} ${v.id}`)).toEqual([]);
    const fits = async (where: string) => expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth), `overflow: ${where}`).toBeLessThanOrEqual(0);
    await page.goto("/");
    const bar = page.getByRole("navigation", { name: "Main" });

    // Everything to start with is on the first screen, and the whole page is a few screens long.
    await expect(page.getByRole("button", { name: "Use a Recovery Key" })).toBeInViewport();
    await expect(bar).toBeHidden();
    expect(await page.evaluate(() => document.documentElement.scrollHeight / window.innerHeight)).toBeLessThan(5.5);
    await axe("page");
    await fits("390");

    await page.evaluate(() => window.scrollTo(0, 500));
    await page.getByRole("button", { name: "Server sees" }).click();
    await expect(page.getByText(/^9f 3c a1/)).toBeVisible();

    // The bar appears with the first scroll. It goes to a section, swiping moves the feature tabs, and a tab moves the cards.
    await expect(bar).toBeVisible();
    await bar.getByRole("link", { name: "Features" }).click();
    await expect(page.getByRole("heading", { name: "One vault for all of it" })).toBeInViewport();
    await expect(bar.getByRole("link", { name: "Features" })).toHaveAttribute("aria-current", "true");
    await page.getByRole("list", { name: "Features" }).evaluate((el) => el.scrollTo({ left: el.clientWidth }));
    await expect(page.getByRole("button", { name: "Codes", exact: true })).toHaveAttribute("aria-pressed", "true");
    await page.getByRole("button", { name: "SSH", exact: true }).click();
    await expect(page.getByRole("img", { name: /Allow SSH signing/ })).toBeInViewport({ ratio: 0.5 });
    await axe("features");

    // Each place opens its steps in a sheet. Back closes it, and the page stays where it was.
    for (const name of ["Your Cloudflare account", "Docker", "This device", "Read the code, check the release"]) {
      const row = page.getByRole("button", { name: new RegExp(`^${name}`) });
      await row.scrollIntoViewIfNeeded();
      const y = await page.evaluate(() => window.scrollY);
      await row.click();
      const sheet = page.getByRole("dialog");
      await expect(sheet).toBeVisible();
      await fits(name);
      await axe(name);
      await page.goBack();
      await expect(sheet).toBeHidden();
      expect(await page.evaluate(() => window.scrollY)).toBe(y);
    }

    // Pull down, tap outside, Escape.
    const row = page.getByRole("button", { name: /^What the server knows/ });
    const closes: (() => Promise<void>)[] = [
      async () => {
        const title = await page.getByRole("dialog").getByRole("heading", { level: 2 }).boundingBox();
        if (title === null) throw new Error("no sheet title");
        await page.mouse.move(title.x + 20, title.y + 5);
        await page.mouse.down();
        await page.mouse.move(title.x + 20, title.y + 160, { steps: 4 });
        await page.mouse.up();
      },
      () => page.mouse.click(195, 20),
      () => page.keyboard.press("Escape"),
    ];
    for (const close of closes) {
      await row.click();
      await expect(page.getByRole("dialog")).toBeVisible();
      await close();
      await expect(page.getByRole("dialog")).toBeHidden();
      await expect.poll(() => page.evaluate(() => (history.state as { urkeySheet?: boolean } | null)?.urkeySheet ?? false)).toBe(false);
    }

    // A small phone and a phone on its side.
    for (const [width, height] of [[320, 568], [844, 390]] as const) {
      await page.setViewportSize({ width, height });
      await expect(page.getByRole("heading", { name: "One vault for all of it" })).toBeAttached();
      await fits(String(width));
      await axe(String(width));
    }
    await page.setViewportSize({ width: 390, height: 844 });
    await page.getByRole("button", { name: /^Hosted by UrKey/ }).click();
    await page.getByRole("dialog").getByRole("button", { name: "Use a setup code" }).click();
    // This local server is open, so the form asks for no code (App.test.tsx covers a server that does).
    await expect(page.getByRole("heading", { name: "Create your vault" })).toBeVisible();
    await expect.poll(() => page.evaluate(() => window.scrollY)).toBe(0);
    expect(errors).toEqual([]);
    await context.close();
  });
}
