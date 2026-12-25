/**
 * Registers the pinning service worker in production and reports a release that waits (R-SEC-12).
 * With a vault in this browser the user approves it; the landing page takes it by itself.
 */
import { useEffect, useSyncExternalStore } from "react";
import { scriptUrl } from "../core/trusted";

export interface UpdateInfo {
  release: string;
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
 * Landing page only: looks for a new release now and each time the page is shown again, and
 * activates it without asking. `hasVault` is asked right before, because another tab may have made a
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
    document.addEventListener("visibilitychange", check);
    return () => document.removeEventListener("visibilitychange", check);
  }, [active]);
  useEffect(() => {
    if (!active || update === null) return;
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
      waiting = {
        release,
        activate: () => {
          approved = true;
          worker.postMessage("activate-update");
        },
      };
      listeners.forEach((l) => l());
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
