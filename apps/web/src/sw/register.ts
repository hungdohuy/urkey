/**
 * Registers the pinning service worker in production and reports a release that waits (R-SEC-12).
 * With a vault in this browser the user approves it; the landing page takes it by itself.
 */
import { useEffect, useSyncExternalStore } from "react";
import { scriptUrl } from "../core/trusted";

/** How often an open landing page looks for a new release. */
const CHECK_MS = 60_000;
/** How long an approved release may stay waiting before the user is told how to finish. */
const HELD_MS = 3000;

export interface UpdateInfo {
  release: string;
  /** `held`: approved, but the browser did not switch. */
  step: "ready" | "switching" | "held";
  activate: () => void;
}

let waiting: UpdateInfo | null = null;
const listeners = new Set<() => void>();

function subscribe(listener: () => void): () => void {
  listeners.add(listener);
  return () => void listeners.delete(listener);
}

/** The release that waits to be activated, if any. */
export function useWaitingUpdate(): UpdateInfo | null {
  return useSyncExternalStore(subscribe, () => waiting);
}

/**
 * Landing page only: looks for a new release now, every minute while the page is visible, and when it is
 * shown again or back online, and activates it without asking. `hasVault` is asked right before, because another tab may have made a
 * vault since this page opened; any doubt counts as "yes" and leaves the approval to the user.
 */
export function useLatestRelease(active: boolean, hasVault: () => Promise<boolean>): void {
  const update = useWaitingUpdate();
  useEffect(() => {
    if (!active || !import.meta.env.PROD || !("serviceWorker" in navigator)) return;
    const check = () => {
      if (document.visibilityState !== "visible") return;
      navigator.serviceWorker.ready.then((reg) => reg.update()).catch(() => undefined); // offline: keep the installed one
    };
    check();
    const timer = setInterval(check, CHECK_MS);
    document.addEventListener("visibilitychange", check);
    window.addEventListener("online", check);
    return () => {
      clearInterval(timer);
      document.removeEventListener("visibilitychange", check);
      window.removeEventListener("online", check);
    };
  }, [active]);
  useEffect(() => {
    if (!active || update?.step !== "ready") return;
    let on = true;
    hasVault().then(
      (yes) => on && !yes && update.activate(),
      () => undefined,
    );
    return () => void (on = false);
  }, [active, update, hasVault]);
}

export function registerServiceWorker(): void {
  if (!import.meta.env.PROD || !("serviceWorker" in navigator)) return;
  let approved = false;
  void navigator.serviceWorker.register(scriptUrl("/sw.js"), { scope: "/" }).then((reg) => {
    const announce = async (worker: ServiceWorker) => {
      let release = "unknown";
      try {
        release = ((await (await fetch("/release.json", { cache: "no-store" })).json()) as { hash: string }).hash;
      } catch {
        /* offline */
      }
      const show = (step: UpdateInfo["step"]) => {
        waiting = { release, step, activate };
        listeners.forEach((l) => l());
      };
      const activate = () => {
        approved = true;
        worker.postMessage("activate-update");
        show("switching");
        // A request to the old worker in the very moment of the switch can leave the new one waiting (seen in
        // Chromium). Asking again does not help, and a reload can hang on the old worker. Closing every tab always
        // works: the browser then switches by itself.
        setTimeout(() => worker.state === "installed" && show("held"), HELD_MS);
      };
      show("ready");
    };
    if (reg.waiting !== null && navigator.serviceWorker.controller !== null) void announce(reg.waiting);
    reg.addEventListener("updatefound", () => {
      const next = reg.installing;
      next?.addEventListener("statechange", () => {
        // Only a *changed* release (an existing controller) needs approval; the first install doesn't.
        if (next.state === "installed" && navigator.serviceWorker.controller !== null) void announce(next);
      });
    });
    // Reload only after the user approved an update (the first install also changes controller).
    navigator.serviceWorker.addEventListener("controllerchange", () => {
      if (approved) location.reload();
    });
  });
}

/** The release hash of the running (pinned) bundle, from the active service worker. */
export function installedRelease(): Promise<string> {
  return new Promise((resolve) => {
    const controller = "serviceWorker" in navigator ? navigator.serviceWorker.controller : null;
    if (!import.meta.env.PROD || controller == null) {
      resolve(import.meta.env.PROD ? "not installed yet" : "development build");
      return;
    }
    const onMessage = (e: MessageEvent<{ release?: string }>) => {
      if (typeof e.data.release === "string") {
        navigator.serviceWorker.removeEventListener("message", onMessage);
        resolve(e.data.release);
      }
    };
    navigator.serviceWorker.addEventListener("message", onMessage);
    controller.postMessage("release");
  });
}
