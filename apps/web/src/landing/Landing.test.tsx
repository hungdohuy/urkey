import { readFileSync } from "node:fs";
import { fireEvent, render, screen, within } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { App } from "../App";
import { CoreError, type CoreClient } from "../core/client";
import { fakeClient } from "../test-fake-client";
import download from "./download.json";
import { Landing } from "./Landing";

beforeEach(() => history.replaceState(null, "", "/"));

describe("landing page (screens.md §3.1)", () => {
  it("is information only: it starts nothing until the vault is opened, also in a browser that holds one", async () => {
    const client = fakeClient({ phase: "locked", email: "a@example.test" });
    const call = vi.spyOn(client, "call");
    const subscribe = vi.spyOn(client, "subscribe");
    render(<App client={client} />);
    expect(screen.getByRole("heading", { level: 2, name: "Open your vault" })).toBeInTheDocument(); // at once, no "Loading…"
    expect(call).not.toHaveBeenCalled();
    expect(subscribe).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: "Sign in on this device" }));
    expect(await screen.findByRole("heading", { name: "Your vault is locked" })).toBeInTheDocument();
    expect(location.hash).toBe("#vault");
    fireEvent.click(screen.getByRole("button", { name: "Back to the homepage" }));
    expect(screen.getByRole("heading", { level: 2, name: "Open your vault" })).toBeInTheDocument();
    expect(location.hash).toBe("");
  });

  it("shows the page even where UrKey can't start, and says so only on sign-in", async () => {
    const client: CoreClient = { call: () => Promise.reject(new CoreError("start_wasm")), subscribe: () => () => undefined, close: () => undefined };
    render(<App client={client} />);
    expect(screen.getByRole("heading", { level: 2, name: "Open your vault" })).toBeInTheDocument();
    expect(screen.queryByRole("alert")).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Sign in on this device" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("blocks WebAssembly");
  });

  it("opens sign-in, setup and recovery from the page, and Back returns to it", async () => {
    render(<App client={fakeClient({}, { accountCreation: "setup_code" })} />);
    for (const [button, heading] of [
      ["Sign in on this device", "Sign in on this device"],
      ["Set up your vault", "Set up your account"],
      ["Use a Recovery Key", "Recover your vault"],
    ] as const) {
      fireEvent.click(screen.getByRole("button", { name: button }));
      expect(await screen.findByRole("heading", { level: 1, name: heading })).toBeInTheDocument();
      fireEvent.click(screen.getByRole("button", { name: "Back" }));
    }
    expect(screen.getByRole("heading", { level: 2, name: "Open your vault" })).toBeInTheDocument();
  });

  it("links only to its own sections and the GitHub repository, and says it is for test data", () => {
    const { container } = render(<Landing onStart={() => undefined} />);
    const links = [...container.querySelectorAll("a")].map((a) => a.getAttribute("href") ?? "");
    expect(links.length).toBeGreaterThan(10);
    const outside = links.filter((h) => !h.startsWith("#"));
    expect(new Set(outside)).toEqual(new Set(["https://github.com/hungdohuy/urkey", `https://github.com/hungdohuy/urkey/releases/tag/v${download.version}`, `https://github.com/hungdohuy/urkey/releases/download/v${download.version}/${download.file}`, "https://github.com/hungdohuy/urkey/blob/main/LICENSE", ...["docs/operations/deploy", "docs/operations/selfhost", "docs/operations/release", "apps/web/public/agent-install"].map((d) => `https://github.com/hungdohuy/urkey/blob/main/${d}.md`)]));
    expect(within(screen.getByRole("banner")).getByRole("link", { name: "GitHub" })).toHaveAttribute("href", "https://github.com/hungdohuy/urkey");
    for (const href of links.filter((h) => h.startsWith("#"))) expect(container.querySelector(`[id="${href.slice(1)}"]`), href).not.toBeNull();
    expect(screen.getByText(/Use test data only for now/)).toBeInTheDocument();
  });

  it("gives steps for each place, chosen from its card, a tab or the arrow keys", () => {
    render(<Landing onStart={() => undefined} />);
    const open = () => screen.getByRole("tabpanel");
    expect(within(open()).getByRole("heading", { name: "Join with a setup code" })).toBeInTheDocument();
    fireEvent.click(screen.getByRole("link", { name: "See the steps for Docker" }));
    expect(within(open()).getByText("docker compose up -d --build")).toBeInTheDocument();
    const docker = screen.getByRole("tab", { name: "Docker" });
    expect(docker).toHaveAttribute("aria-selected", "true");
    fireEvent.keyDown(docker, { key: "ArrowRight" });
    expect(screen.getByRole("tab", { name: "This Mac only" })).toHaveFocus();
    expect(within(open()).getByText(`shasum -a 256 ~/Downloads/${download.file}`)).toBeInTheDocument();
    fireEvent.click(screen.getByRole("tab", { name: "Cloudflare" }));
    expect(within(open()).getByText("scripts/deploy.sh api --first")).toBeInTheDocument();
    expect(screen.getAllByRole("tabpanel")).toHaveLength(1);
  });

  it("shows the version of the published Mac download, which is never newer than this app", () => {
    render(<Landing onStart={() => undefined} />);
    // The same after a release (scripts/release.sh sets both); older while the next version is not published yet.
    expect(download.version.localeCompare(__APP_VERSION__, "en", { numeric: true })).toBeLessThanOrEqual(0);
    expect(download.file).toBe(`UrKey-${download.version}.dmg`);
    expect(download.sha256).toMatch(/^[0-9a-f]{64}$/);
    expect(screen.getByText(`${download.version}, alpha`)).toBeInTheDocument();
    expect(screen.getAllByText(download.sha256)).toHaveLength(2); // the release card and the Mac guide
    const link = screen.getByRole("link", { name: "Download for Mac" });
    expect(link.closest("div:has(h1)")).not.toBeNull(); // in the first view
    expect(link).toHaveAttribute("href", expect.stringContaining(`/v${download.version}/${download.file}`));
  });

  it("offers the installer from its own address, for the same release, and a message for an AI agent that keeps secrets out of it", () => {
    render(<Landing onStart={() => undefined} />);
    const installer = readFileSync("public/install.sh", "utf8");
    expect(installer).toContain(`\nVERSION=${download.version}\n`);
    expect(installer).toContain(`\nAPP_SHA256=${download.sha256}\n`);
    expect(installer).toMatch(/\nURK_SHA256=[0-9a-f]{64}\n/);
    const line = `curl -fsSL ${window.location.origin}/install.sh | sh`;
    for (const tab of ["Hosted by UrKey", "Cloudflare", "Docker", "This Mac only"]) {
      fireEvent.click(screen.getByRole("tab", { name: tab }));
      const guide = within(screen.getByRole("tabpanel"));
      expect(guide.getByRole("group", { name: "For your AI agent" })).toHaveTextContent(/agent-install\.md .*Never ask me for a password, key or setup code/);
      expect(guide.queryAllByText(line)).toHaveLength(tab === "This Mac only" ? 0 : 1); // urk needs a server
      expect(guide.queryAllByText(`${line} -s -- app`)).toHaveLength(tab === "Cloudflare" ? 0 : 1);
    }
  });

  it("presents one-time codes as a feature of their own", () => {
    render(<Landing onStart={() => undefined} />);
    expect(screen.getByRole("heading", { level: 2, name: /one-time codes/i })).toBeInTheDocument();
    expect(screen.getAllByRole("link", { name: "Codes" })[0]).toHaveAttribute("href", "#codes");
    expect(screen.getByRole("heading", { level: 2, name: "Everything in UrKey today" })).toBeInTheDocument();
  });

  it("offers four places for the vault, and says that the one without a server is for the Mac and that folder sync is planned", () => {
    render(<Landing onStart={() => undefined} />);
    const status = (name: string) => within(screen.getByRole("heading", { level: 3, name }).closest("li")!).getByText(/^(Available|By invitation|Planned)$/).textContent;
    expect(["Hosted by UrKey", "Your Cloudflare account", "Docker", "This device"].map(status)).toEqual(["By invitation", "Available", "Available", "Available"]);
    const device = within(screen.getByRole("heading", { level: 3, name: "This device" }).closest("li")!);
    expect(device.getByText("Mac")).toBeInTheDocument();
    expect(device.getByText(/only copy.*Dropbox is planned/)).toBeInTheDocument();
  });

  it("claims zero knowledge and post-quantum safety for the vault only, never for signing in", () => {
    const { container } = render(<Landing onStart={() => undefined} />);
    expect(screen.getByRole("heading", { level: 2, name: /zero knowledge/i })).toBeInTheDocument();
    expect(screen.getByRole("heading", { level: 3, name: "The server can see" })).toBeInTheDocument();
    expect(screen.getByRole("heading", { level: 2, name: /harvest now, decrypt later/i })).toBeInTheDocument();
    // Signing in is not post-quantum until ADR 0029 ships, so every such claim must name the vault or its encryption.
    const claims = [...container.querySelectorAll("p, li, h2, h3")].filter((el) => /post-quantum/i.test(el.textContent) && el.querySelector("p, li") === null);
    expect(claims.length).toBeGreaterThan(0);
    for (const el of claims) expect(el.textContent).toMatch(/vault/i);
  });

  it("describes every animated diagram, and one button pauses and restarts all motion", () => {
    const { container } = render(<Landing onStart={() => undefined} />);
    for (const name of [/unreadable bytes/, /quantum computer attacks/, /copies the hidden password/, /counts down 30 seconds/, /One vault in the middle/, /Allow SSH signing/, /Argon2id/]) expect(screen.getByRole("img", { name })).toBeInTheDocument();
    const page = container.querySelector("#top")!;
    fireEvent.click(screen.getByRole("button", { name: "Pause animations" }));
    expect(page).toHaveAttribute("data-paused");
    fireEvent.click(screen.getByRole("button", { name: "Play animations" }));
    expect(page).not.toHaveAttribute("data-paused");
  });

  it("opens and closes the phone menu", () => {
    render(<Landing onStart={() => undefined} />);
    const toggle = screen.getByRole("button", { name: "Open menu" });
    fireEvent.click(toggle);
    expect(toggle).toHaveAttribute("aria-expanded", "true");
    fireEvent.click(within(screen.getByRole("navigation", { name: "Main" })).getByRole("link", { name: "Security" }));
    expect(toggle).toHaveAttribute("aria-expanded", "false");
    fireEvent.click(toggle);
    fireEvent.keyDown(window, { key: "Escape" });
    expect(toggle).toHaveAttribute("aria-expanded", "false");
  });
});
