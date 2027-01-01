/** In-memory CoreClient for component tests (no WASM, no network). Values are test-only. */
import { CoreError, type CoreClient } from "./core/client";
import type { AppState, ItemBody, ItemSummary, ItemVault, Methods, Notice } from "./core/protocol";

export function fakeClient(
  initial: Partial<AppState> = {},
  opts: { unknownDevice?: boolean; accountCreation?: "setup_code" | "open" } = {},
): CoreClient & { items: Map<string, ItemBody>; reregistered: () => number; lastSetupCode: () => string | undefined } {
  let state: AppState = { phase: "welcome", email: null, deviceName: null, apiOrigin: "http://api.test", lockReason: null, ...initial };
  const listeners = new Set<(n: Notice) => void>();
  const items = new Map<string, ItemBody>();
  const vaults = new Map<string, string>();
  let n = 0;
  let unknownDevice = opts.unknownDevice === true;
  const statusNow = () => ({ pending: 0, conflicts: 0, quarantined: 0, failed: 0, rollback: false, unread_events: 0, state: unknownDevice ? ("error" as const) : ("synced" as const), lastSyncAt: null, unknownDevice });
  let reregisterCalls = 0;
  let lastSetupCode: string | undefined;
  const emit = (x: Notice) => listeners.forEach((l) => l(x));
  const set = (p: Partial<AppState>) => {
    state = { ...state, ...p };
    emit({ notice: "state", state });
    return state;
  };
  const summary = (id: string, b: ItemBody): ItemSummary => ({
    id,
    type: b.type,
    title: b.title,
    subtitle: typeof b.fields["username"] === "string" ? b.fields["username"] : "",
    favorite: b.favorite === true,
    tags: b.tags ?? [],
    pending: false,
    conflict: false,
    editable: true,
    has_totp: false,
    host: "",
    updated_at: "2026-11-26T10:00:00Z",
    vault_id: b.vault_id !== undefined && vaults.has(b.vault_id) ? b.vault_id : null,
  });
  const handlers: Partial<{ [M in keyof Methods]: (p: Methods[M]["params"]) => Methods[M]["result"] }> = {
    init: () => state,
    getSettings: () => ({ autoLockMinutes: 10, theme: "system" }),
    serverInfo: () => ({ accountCreation: opts.accountCreation ?? "open" }),
    createAccount: ({ email, setupCode }) => {
      if (opts.accountCreation === "setup_code" && setupCode !== "ABCDE-FGHIJ-KLMNO-PQRST-UVWXY-Z") throw new CoreError("registration_closed");
      lastSetupCode = setupCode;
      set({ phase: "unlocked", email });
      return { secretKeyText: "UK1-AAAAAA-BBBBB-CCCCC-DDDDD-EEEEEZ", recoveryKeyText: "UKR1-AAAA-BBBB-CCCC-DDDD-EEEE-FFFF-GGGG-HHHH-JJJJ-KKKK-MMMM-NNNN-PQRS7" };
    },
    unlock: ({ password }) => {
      if (password !== "correct horse") throw new CoreError("decrypt");
      return set({ phase: "unlocked" });
    },
    lock: ({ reason }) => set({ phase: "locked", lockReason: reason }),
    listItems: () => [...items].map(([id, b]) => summary(id, b)),
    getItem: ({ id }) => {
      const b = items.get(id);
      if (b === undefined) throw new CoreError("invalid: unknown item");
      return { ...b, id, editable: true, fields: { ...b.fields, password: null, has_password: typeof b.fields["password"] === "string" && b.fields["password"] !== "" } };
    },
    getItemForEdit: ({ id }) => items.get(id) as ItemBody,
    reveal: ({ id, field }) => {
      const v = items.get(id)?.fields[field];
      return typeof v === "string" ? v : "";
    },
    saveItem: ({ id, item }) => {
      const key = id ?? `item${String(++n)}`;
      items.set(key, item);
      emit({ notice: "items_changed" });
      return key;
    },
    deleteItem: ({ id }) => {
      items.delete(id);
      emit({ notice: "items_changed" });
      return null;
    },
    listVaults: () => [...vaults].map(([id, name]): ItemVault => ({ id, name })).sort((a, b) => a.name.localeCompare(b.name)),
    saveVault: ({ id, name }) => {
      const key = id ?? `vault${String(++n)}`;
      vaults.set(key, name.trim());
      emit({ notice: "items_changed" });
      return key;
    },
    deleteVault: ({ id }) => {
      vaults.delete(id);
      emit({ notice: "items_changed" });
      return null;
    },
    moveItem: ({ id, vaultId }) => {
      items.set(id, { ...(items.get(id) as ItemBody), vault_id: vaultId ?? undefined });
      emit({ notice: "items_changed" });
      return null;
    },
    forget: () => set({ phase: "welcome", email: null }),
    status: () => statusNow(),
    sync: () => statusNow(),
    reregisterDevice: () => {
      reregisterCalls += 1;
      unknownDevice = false;
      const st = statusNow();
      emit({ notice: "sync", status: st }); // the real worker pushes status the same way
      return st;
    },
    generatePassword: () => ({ value: "Gen3rated-Passw0rd!", bits: 120 }),
    generatePassphrase: () => ({ value: "alpha-bravo-charlie-delta", bits: 51 }),
  };
  return {
    items,
    reregistered: () => reregisterCalls,
    lastSetupCode: () => lastSetupCode,
    call(method, params) {
      const h = handlers[method] as ((p: unknown) => unknown) | undefined;
      if (h === undefined) return Promise.reject(new CoreError("unsupported"));
      try {
        return Promise.resolve(h(params) as never);
      } catch (e) {
        return Promise.reject(e instanceof Error ? e : new CoreError("error"));
      }
    },
    subscribe(fn) {
      listeners.add(fn);
      if (unknownDevice) queueMicrotask(() => fn({ notice: "sync", status: statusNow() }));
      return () => listeners.delete(fn);
    },
    close: () => undefined,
  };
}
