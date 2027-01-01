import { useCallback, useEffect, useLayoutEffect, useMemo, useState } from "react";
import { registerServiceWorker, useLatestRelease, useWaitingUpdate } from "./sw/register";
import { UpdateNotice } from "./sw/UpdateNotice";
import { AppProvider, useApp } from "./app/context";
import { createWorkerClient, type CoreClient } from "./core/client";
import { hasSavedVault } from "./core/idb";
import type { StartMode } from "./landing/content";
import { Landing } from "./landing/Landing";
import { LockScreen, Revoked, Welcome } from "./screens/Onboarding";
import { Toasts } from "./ui/kit";
import { Vault } from "./vault/Vault";

/** The vault's address. Everything else is the homepage, which is information only: no worker, no server, no storage. */
const VAULT = "#vault";

function Root({ start, onStart }: { start: StartMode; onStart: (mode: StartMode) => void }) {
  const { state, fatal, home } = useApp();
  // Keep the onboarding flow on screen until the Emergency Kit is confirmed, even though the
  // vault is already unlocked (screens.md §3.2 step 4).
  const [kitHold, setKitHold] = useState(false);
  useEffect(() => {
    const on = () => setKitHold(true);
    const off = () => setKitHold(false);
    window.addEventListener("urkey:kit-start", on);
    window.addEventListener("urkey:kit-done", off);
    window.addEventListener("urkey:kit-cancel", off);
    return () => {
      window.removeEventListener("urkey:kit-start", on);
      window.removeEventListener("urkey:kit-done", off);
      window.removeEventListener("urkey:kit-cancel", off);
    };
  }, []);
  // The browser's Back returns to the homepage, but never throws away an open vault or an Emergency Kit.
  const stay = kitHold || state.phase === "unlocked";
  useEffect(() => {
    const onPop = () => {
      if (location.hash === VAULT) return;
      if (stay) history.replaceState(null, "", VAULT);
      else home();
    };
    window.addEventListener("popstate", onPop);
    return () => window.removeEventListener("popstate", onPop);
  }, [stay, home]);
  // Once there was a vault here, removing it leads to sign-in, not to the button used at the start.
  useEffect(() => {
    if (state.phase === "locked" || state.phase === "revoked") onStart("signin");
  }, [state.phase, onStart]);
  useEffect(() => {
    document.title = state.phase === "locked" ? "UrKey — Locked" : "UrKey";
  }, [state.phase]);

  if (state.phase === "welcome" || (kitHold && state.phase === "unlocked")) return <Welcome key="onboarding" start={start} />;
  if (state.phase === "locked") return <LockScreen />;
  if (state.phase === "revoked") return <Revoked />;
  if (state.phase === "unlocked") return <Vault />;
  if (fatal !== null)
    return (
      <div role="alert" style={{ padding: "var(--space-8)" }}>
        <strong>UrKey couldn&apos;t start.</strong> {fatal} <a href="/">Back to the homepage</a>
      </div>
    );
  return <div role="status" style={{ padding: "var(--space-8)" }}>Loading…</div>;
}

let defaultClient: CoreClient | null = null;

const STUCK_MS = 5000;

/**
 * Announces a new release waiting in the service worker; with a vault in this browser, activation needs
 * the user's approval (R-SEC-12). Without one (`welcome`) the homepage takes it by itself, so there
 * is nothing to ask. A release that never gets past loading can still be replaced.
 */
function UpdateBanner() {
  const { state } = useApp();
  const update = useWaitingUpdate();
  const [dismissed, setDismissed] = useState<string | null>(null);
  const [stuck, setStuck] = useState(false);
  useEffect(() => {
    if (state.phase !== "loading") return;
    const timer = setTimeout(() => setStuck(true), STUCK_MS);
    return () => clearTimeout(timer);
  }, [state.phase]);
  if (update === null || update.release === dismissed || state.phase === "welcome" || (state.phase === "loading" && !stuck)) return null;
  return (
    <div role="alert" style={{ position: "fixed", top: 0, left: 0, right: 0, zIndex: 60, background: "var(--warn-bg)", color: "var(--warn)", padding: "var(--space-2) var(--space-4)", display: "flex", gap: "var(--space-3)", alignItems: "center", flexWrap: "wrap" }}>
      <UpdateNotice update={update} />
      <button type="button" onClick={() => setDismissed(update.release)}>
        Not now
      </button>
    </div>
  );
}

/** The homepage. A new release is taken here without asking, unless this browser holds a vault (R-SEC-12). */
function Home({ onStart }: { onStart: (mode: StartMode) => void }) {
  useLatestRelease(hasSavedVault);
  useEffect(() => {
    document.title = "UrKey";
  }, []);
  return <Landing onStart={onStart} />;
}

/**
 * Application root: the homepage, or the vault at `#vault`. The core worker, with its checks of the browser, starts only
 * when the vault is opened. `client` is injectable for tests; the app uses one core worker at a time.
 */
export function App({ client }: { client?: CoreClient }) {
  const [start, setStart] = useState<StartMode | null>(() => (location.hash === VAULT ? "signin" : null));
  const open = start !== null;
  const core = useMemo(() => (open ? (client ?? (defaultClient ??= createWorkerClient())) : null), [client, open]);
  useEffect(() => {
    if (client === undefined) registerServiceWorker();
  }, [client]);
  // A link or bookmark to the vault, followed while the homepage is open.
  useEffect(() => {
    if (open) return;
    const onPop = () => location.hash === VAULT && setStart("signin");
    window.addEventListener("popstate", onPop);
    return () => window.removeEventListener("popstate", onPop);
  }, [open]);
  // The forms are short and the homepage is long: start each at its top.
  useLayoutEffect(() => {
    document.documentElement.scrollTop = 0;
  }, [open]);
  const enter = useCallback((mode: StartMode) => {
    history.pushState(null, "", VAULT);
    setStart(mode);
  }, []);
  const home = useCallback(() => {
    if (location.hash === VAULT) history.replaceState(null, "", location.pathname);
    if (defaultClient !== null) {
      defaultClient.close();
      defaultClient = null;
    }
    setStart(null);
  }, []);
  if (core === null || start === null) return <Home onStart={enter} />;
  return (
    <AppProvider client={core} onHome={home}>
      {client === undefined && <UpdateBanner />}
      <Root start={start} onStart={setStart} />
      <Toasts />
    </AppProvider>
  );
}
