import { act, fireEvent, render, screen, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import download from "./download.json";
import { ALL, HOMES, KNOWS, SAFETY } from "./content";
import { Landing } from "./Landing";

/** jsdom has neither media queries nor modal dialogs; the browser behaviour is covered by e2e/landing.spec.ts. */
beforeEach(() => {
  vi.stubGlobal("matchMedia", (media: string) => ({ media, matches: media.includes("639px"), addEventListener: () => undefined, removeEventListener: () => undefined }));
  HTMLDialogElement.prototype.showModal = function () {
    this.open = true;
  };
  HTMLDialogElement.prototype.close = function () {
    this.open = false;
  };
});
afterEach(() => vi.unstubAllGlobals());

const back = () => act(() => new Promise<void>((done) => {
  window.addEventListener("popstate", () => setTimeout(done, 5), { once: true });
  history.back();
}));

describe("landing page on a phone (screens.md §3.1)", () => {
  it("starts sign-in, setup and recovery from the first screen", () => {
    const onStart = vi.fn();
    render(<Landing creation="setup_code" onStart={onStart} />);
    for (const name of ["Sign in on this device", "First time? Use a setup code", "Use a Recovery Key", "Set up your vault"]) fireEvent.click(screen.getByRole("button", { name }));
    expect(onStart.mock.calls).toEqual([["signin"], ["setup"], ["recover"], ["setup"]]);
    expect(screen.queryByRole("button", { name: "Create a new vault" })).toBeNull();
    expect(screen.getByText(/Use test data only for now/)).toBeInTheDocument();
  });

  it("keeps every claim and limit of the wide page, one tap away", async () => {
    render(<Landing creation="setup_code" onStart={() => undefined} />);
    const open = async (name: RegExp, check: (sheet: ReturnType<typeof within>) => void) => {
      fireEvent.click(screen.getByRole("button", { name }));
      check(within(screen.getByRole("dialog")));
      await back();
      expect(screen.queryByRole("dialog")).toBeNull();
    };
    await open(/^What the server knows/, (x) => KNOWS.forEach(([, title, lines]) => [title, ...lines.map(([, l]) => l)].forEach((t) => expect(x.getByText(t)).toBeInTheDocument())));
    await open(/^Everything in UrKey today/, (x) => ALL.forEach(([, area, lines]) => [area, ...lines].forEach((t) => expect(x.getByText(t)).toBeInTheDocument())));
    expect(screen.getByText("Not post-quantum yet: signing in")).toBeInTheDocument(); // on the page itself, and drop only when ADR 0029 ships
    await open(/^Why recorded data stays shut/, (x) => expect(x.getByText(/could imitate you to the server/)).toBeInTheDocument());
    await open(/^How your key is made/, (x) => expect(x.getByRole("img", { name: /Argon2id/ })).toBeInTheDocument());
    await open(/^Read the code/, (x) => {
      expect(x.getByText(download.sha256)).toBeInTheDocument();
      expect(x.getByRole("link", { name: "Download for Mac" })).toHaveAttribute("href", expect.stringContaining(download.file));
    });
    await open(/^Docker/, (x) => expect(x.getByText("docker compose up -d --build")).toBeInTheDocument());
    await open(/^This device/, (x) => expect(x.getByText(/This Mac has the only copy/)).toBeInTheDocument());
    for (const { name } of HOMES) expect(screen.getByRole("button", { name: new RegExp(`^${name}`) })).toBeInTheDocument();
    for (const [, name] of SAFETY) expect(screen.getByRole("heading", { level: 3, name })).toBeInTheDocument();
  });

  it("shows one item from both sides, and one button pauses all motion", () => {
    const { container } = render(<Landing creation="setup_code" onStart={() => undefined} />);
    expect(screen.getByText("blue-canoe-42")).toBeVisible();
    fireEvent.click(screen.getByRole("button", { name: "Server sees" }));
    expect(screen.getByRole("button", { name: "Server sees" })).toHaveAttribute("aria-pressed", "true");
    fireEvent.click(screen.getByRole("button", { name: "Pause animations", hidden: true }));
    expect(container.querySelector("#top")).toHaveAttribute("data-paused");
  });
});
