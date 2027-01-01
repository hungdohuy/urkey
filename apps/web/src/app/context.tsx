/** App-wide state: the core client, worker state, sync status, item list, toasts, settings. */
import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { CoreError, type CoreClient } from "../core/client";
import type { AppState, ItemSummary, ItemVault, Method, Methods, Settings, SyncStatus } from "../core/protocol";

export interface Toast {
  id: number;
  text: string;
  tone: "info" | "ok" | "error";
  action?: { label: string; run: () => void };
}

interface Ctx {
  call: <M extends Method>(method: M, params: Methods[M]["params"]) => Promise<Methods[M]["result"]>;
  state: AppState;
  sync: SyncStatus | null;
  items: ItemSummary[];
  /** The vaults the user made (ADR 0031); Personal is not in it. */
  vaults: ItemVault[];
  refreshItems: () => Promise<void>;
  toast: (text: string, tone?: Toast["tone"], action?: Toast["action"]) => void;
  toasts: Toast[];
  dismiss: (id: number) => void;
  settings: Settings;
  saveSettings: (s: Settings) => Promise<void>;
  /** Why the core worker failed to start, as text for the user. */
  fatal: string | null;
  /** Back to the homepage. Ends the core worker. */
  home: () => void;
}

const AppCtx = createContext<Ctx | null>(null);

export function useApp(): Ctx {
  const c = useContext(AppCtx);
  if (c === null) throw new Error("useApp outside provider");
  return c;
}

/** Why UrKey didn't start (the `start_*` codes of the worker's `init`). */
function startErrorText(e: unknown): string {
  const map: Record<string, string> = {
    start_wasm: "This browser blocks WebAssembly, which UrKey needs to decrypt your vault. Allow it for this site, or use another browser.",
    start_storage: "This browser doesn't let UrKey store data. Leave private browsing or allow storage for this site, then reload.",
    start_saved_vault: "This version of UrKey can't read the vault saved in this browser. Nothing was deleted.",
  };
  return map[e instanceof CoreError ? e.code : ""] ?? "Something went wrong. Reload the page to try again.";
}

/** User-facing text for error codes from the core (never echoes data). */
export function errorText(e: unknown): string {
  const code = e instanceof CoreError ? e.code : "error";
  const map: Record<string, string> = {
    decrypt: "Couldn't unlock. Check your master password and try again.",
    network: "Can't reach the server. Check your connection and try again.",
    unauthorized: "The server refused the sign-in. Check your email, Secret Key and master password.",
    email_taken: "An account with this email already exists.",
    registration_closed: "This server didn't accept that setup code. Check it, or ask the server's administrator for a new one (it may be used up, expired or made for another email).",
    rate_limited: "Too many attempts. Wait a minute and try again.",
    device_revoked: "This device was removed from your account.",
    update_required: "This version of UrKey is too old. Reload to update.",
    secret_key_missing: "This device no longer has your Secret Key. Sign in again.",
    vault_changed: "Your vault changed while preparing this. Try again.",
    read_only: "This item was made by a newer version of UrKey and can't be edited here.",
    locked: "Your vault is locked.",
    unconfirmed: "We couldn't reach the server to confirm the change. Remember both passwords; after you reconnect, the vault asks for the one that is active.",
  };
  if (code.startsWith("invalid: ")) return code.slice(9).replace(/^./, (c) => c.toUpperCase()) + ".";
  return map[code] ?? "Something went wrong. Try again.";
}

const DEFAULT_SETTINGS: Settings = { autoLockMinutes: 10, theme: "system" };

export function AppProvider({ client, onHome, children }: { client: CoreClient; onHome: () => void; children: ReactNode }) {
  const [state, setState] = useState<AppState>({ phase: "loading", email: null, deviceName: null, apiOrigin: "", lockReason: null });
  const [sync, setSync] = useState<SyncStatus | null>(null);
  const [items, setItems] = useState<ItemSummary[]>([]);
  const [vaults, setVaults] = useState<ItemVault[]>([]);
  const [toasts, setToasts] = useState<Toast[]>([]);
  const [settings, setSettings] = useState<Settings>(DEFAULT_SETTINGS);
  const [fatal, setFatal] = useState<string | null>(null);
  const toastId = useRef(1);
  const phaseRef = useRef(state.phase);
  useEffect(() => {
    phaseRef.current = state.phase;
  }, [state.phase]);

  const refreshItems = useCallback(async () => {
    if (phaseRef.current !== "unlocked") return;
    try {
      const [nextItems, nextVaults] = await Promise.all([client.call("listItems", undefined), client.call("listVaults", undefined)]);
      setItems(nextItems);
      setVaults(nextVaults);
    } catch {
      /* locked meanwhile */
    }
  }, [client]);

  useEffect(() => {
    const off = client.subscribe((n) => {
      if (n.notice === "state") {
        phaseRef.current = n.state.phase;
        setState(n.state);
        if (n.state.phase !== "unlocked") {
          setItems([]);
          setVaults([]);
        } else void refreshItems();
      } else if (n.notice === "sync") setSync(n.status);
      else void refreshItems();
    });
    void client.call("init", undefined).then(async (s) => {
      phaseRef.current = s.phase;
      setState(s);
      setSettings(await client.call("getSettings", undefined));
      if (s.phase === "unlocked") await refreshItems();
    }).catch((e: unknown) => {
      setFatal(startErrorText(e));
    });
    return off;
  }, [client, refreshItems]);

  useEffect(() => {
    const root = document.documentElement;
    if (settings.theme === "system") root.removeAttribute("data-theme");
    else root.setAttribute("data-theme", settings.theme);
    return () => root.removeAttribute("data-theme"); // the homepage follows the system
  }, [settings.theme]);

  const toast = useCallback((text: string, tone: Toast["tone"] = "info", action?: Toast["action"]) => {
    const id = toastId.current++;
    setToasts((t) => [...t, { id, text, tone, ...(action === undefined ? {} : { action }) }]);
    setTimeout(() => {
      setToasts((t) => t.filter((x) => x.id !== id));
    }, action === undefined ? 3500 : 10000);
  }, []);

  const value = useMemo<Ctx>(
    () => ({
      call: (m, p) => client.call(m, p),
      state,
      sync,
      items,
      vaults,
      refreshItems,
      toast,
      toasts,
      dismiss: (id) => {
        setToasts((t) => t.filter((x) => x.id !== id));
      },
      settings,
      fatal,
      home: onHome,
      saveSettings: async (s) => {
        await client.call("setSettings", s);
        setSettings(s);
      },
    }),
    [client, state, sync, items, vaults, refreshItems, toast, toasts, settings, fatal, onHome],
  );
  return <AppCtx.Provider value={value}>{children}</AppCtx.Provider>;
}
