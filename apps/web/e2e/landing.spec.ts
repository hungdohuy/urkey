/** The landing page as served in production (ux/screens.md §3.1, §8): accessible, no overflow, nothing from other origins. */
import AxeBuilder from "@axe-core/playwright";
import { expect, test } from "@playwright/test";

test("a missing file is a 404, never the page", async ({ request }) => {
  for (const path of ["/assets/missing.js", "/assets/missing.css", "/missing"]) expect((await request.get(path)).status(), path).toBe(404);
  expect((await request.get("/")).status()).toBe(200);
});

for (const colorScheme of ["light", "dark"] as const) {
  test(`landing page, ${colorScheme}: accessible at every width, own origin only`, async ({ browser, baseURL }) => {
    const context = await browser.newContext({ colorScheme, reducedMotion: "reduce", ...(baseURL === undefined ? {} : { baseURL }) });
    const page = await context.newPage();
    const errors: string[] = [];
    const hosts = new Set<string>();
    page.on("console", (m) => m.type() === "error" && errors.push(m.text()));
    page.on("request", (r) => /^https?:/.test(r.url()) && hosts.add(new URL(r.url()).hostname));
    await page.goto("/");
    await expect(page.getByRole("button", { name: "Use a Recovery Key" })).toBeVisible();
    for (const width of [1280, 1024, 768, 390]) {
      await page.setViewportSize({ width, height: 800 });
      expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth), `overflow at ${String(width)}`).toBeLessThanOrEqual(0);
      const axe = await new AxeBuilder({ page }).analyze();
      expect(axe.violations.map((v) => `${String(width)} ${v.id}`)).toEqual([]);
    }
    // The other guides, at phone width: the commands scroll inside their box.
    for (const name of ["Cloudflare", "Docker", "This Mac only"]) {
      await page.getByRole("tab", { name }).click();
      expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth), `overflow in ${name}`).toBeLessThanOrEqual(0);
      expect((await new AxeBuilder({ page }).include("#guides").analyze()).violations.map((v) => `${name} ${v.id}`)).toEqual([]);
    }
    await page.getByRole("button", { name: "Open menu" }).click();
    await page.getByRole("navigation", { name: "Main" }).getByRole("link", { name: "Recovery" }).click();
    await expect(page.getByRole("heading", { name: /lost phone/ })).toBeInViewport();
    await page.getByRole("button", { name: "Sign in", exact: true }).last().click();
    await expect(page.getByLabel("Secret Key")).toBeVisible();
    await expect.poll(() => page.evaluate(() => window.scrollY)).toBe(0);
    expect(errors).toEqual([]);
    expect([...hosts]).toEqual([new URL(page.url()).hostname]);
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
