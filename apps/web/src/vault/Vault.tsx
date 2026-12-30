/** The vault: sidebar, list and detail panes (ux/screens.md §2, §3.6–3.8), shortcuts, auto-lock. */
import * as Menu from "@radix-ui/react-dropdown-menu";
import { useCallback, useEffect, useMemo, useRef, useState, useSyncExternalStore } from "react";
import { errorText, useApp } from "../app/context";
import type { ItemSummary } from "../core/protocol";
import {
  AddIcon, AllItemsIcon, BackIcon, FavoriteIcon, GenerateIcon, LockIcon, LoginIcon, NoteIcon, NotSyncedIcon, RefreshIcon, SettingsIcon, SshIcon, SyncErrorIcon, SyncedIcon, TagIcon, WarningIcon,
} from "../ui/icons";
import { Actions, Banner, BrandMark, Button, EmptyState, IconButton, Modal, TypeTile, Wordmark, css, useTick } from "../ui/kit";
import { Glide } from "../ui/Glide";
import emptyArt from "../landing/img/welcome.webp";
import { Attention } from "./Attention";
import { GeneratorPage } from "./Generator";
import { Overview, TypeCards } from "./Overview";
import { ItemDetail } from "./ItemDetail";
import { ItemEditor } from "./ItemEditor";
import { SettingsPage } from "./Settings";
import { inVault, PERSONAL, VaultSwitcher, type VaultScope } from "./Vaults";
import s from "./vault.module.css";

export type Category = "all" | "favorites" | "login" | "note" | "ssh_key" | "attention" | "settings" | "generator" | `tag:${string}`;
type Mode = { kind: "view" } | { kind: "edit"; id: string } | { kind: "new"; type: "login" | "note" | "ssh_key" };

const NAV: { id: Category; label: string; icon: React.ReactNode }[] = [
  { id: "all", label: "All items", icon: <AllItemsIcon size={16} /> },
  { id: "favorites", label: "Favorites", icon: <FavoriteIcon size={16} /> },
  { id: "login", label: "Logins", icon: <LoginIcon size={16} aria-hidden="true" /> },
  { id: "note", label: "Secure Notes", icon: <NoteIcon size={16} aria-hidden="true" /> },
  { id: "ssh_key", label: "SSH Keys", icon: <SshIcon size={16} aria-hidden="true" /> },
];

function inCategory(i: ItemSummary, c: Category): boolean {
  if (c === "all") return true;
  if (c === "favorites") return i.favorite;
  if (c.startsWith("tag:")) return i.tags.includes(c.slice(4));
  return i.type === c;
}

/** Many tags would push everything else away: the rest is behind "Show all". */
const FEW_TAGS = 5;

const typing = (e: KeyboardEvent) => {
  const t = e.target as HTMLElement | null;
  return t !== null && (t.tagName === "INPUT" || t.tagName === "TEXTAREA" || t.tagName === "SELECT" || t.isContentEditable);
};

/** The width at which the sidebar gives way to the bar at the thumb; the same as in vault.module.css. */
const PHONE = "(max-width: 767px)";
function usePhone(): boolean {
  const query = () => (typeof window.matchMedia === "function" ? window.matchMedia(PHONE) : null);
  return useSyncExternalStore(
    (changed) => {
      const q = query();
      q?.addEventListener("change", changed);
      return () => q?.removeEventListener("change", changed);
    },
    () => query()?.matches ?? false,
  );
}

function SyncIndicator() {
  const { sync, call } = useApp();
  const st = sync?.state ?? "synced";
  const pending = sync?.pending ?? 0;
  const attention = (sync?.conflicts ?? 0) > 0;
  const Icon = st === "offline" ? NotSyncedIcon : st === "error" || st === "update_required" ? SyncErrorIcon : st === "syncing" ? RefreshIcon : attention ? WarningIcon : pending > 0 ? NotSyncedIcon : SyncedIcon;
  const color = st === "synced" && pending === 0 && !attention ? "var(--ok)" : st === "offline" ? "var(--text-3)" : st === "error" || st === "update_required" ? "var(--danger)" : "var(--warn)";
  const text =
    st === "syncing"
      ? "Syncing…"
      : st === "offline"
        ? `Offline${pending > 0 ? ` (${String(pending)} pending)` : ""}`
        : st === "error"
          ? "Sync error"
          : st === "update_required"
            ? "Update required"
            : attention
              ? "Needs attention"
              : pending > 0
                ? `${String(pending)} not synced`
                : "Synced";
  return (
    <div className={s.sync} role="status" aria-live="polite">
      <Icon size={16} color={color} style={{ flex: "none" }} aria-hidden="true" />
      <span className={s.syncText}>{text}</span>
      <span style={{ marginLeft: "auto" }}>
        <IconButton label="Sync now" onClick={() => void call("sync", undefined)}>
          <RefreshIcon size={14} />
        </IconButton>
      </span>
    </div>
  );
}

function Notices({ onOpen }: { onOpen: () => void }) {
  const { sync, call, toast } = useApp();
  const [busy, setBusy] = useState(false);
  if ((sync?.unread_events ?? 0) === 0 && sync?.rollback !== true && (sync?.quarantined ?? 0) === 0 && sync?.unknownDevice !== true) return null;
  const reregister = () => {
    setBusy(true);
    void call("reregisterDevice", undefined)
      .then(() => toast("This device is signed in again. Your data on it was kept.", "ok"))
      .catch((e: unknown) => toast(errorText(e), "error"))
      .finally(() => setBusy(false));
  };
  return (
    <div style={{ padding: "var(--space-2) var(--space-3) 0" }}>
      {sync?.unknownDevice === true && (
        <Banner tone="warn">
          <span>The server doesn&apos;t recognise this device. This happens when the server was restored from an older backup. Your data on this device is kept.</span>
          <Button variant="ghost" disabled={busy} onClick={reregister}>
            {busy ? "Signing in…" : "Sign this device in again"}
          </Button>
        </Banner>
      )}
      {sync?.rollback === true && <Banner tone="danger">The server returned older data than this device has seen. Syncing is paused.</Banner>}
      {(sync?.quarantined ?? 0) > 0 && <Banner tone="danger">Some changes from the server failed integrity checks and were not applied.</Banner>}
      {(sync?.unread_events ?? 0) > 0 && (
        <Banner tone="info">
          <span>Security activity on your account.</span>
          <Button variant="ghost" onClick={onOpen}>
            Review
          </Button>
        </Banner>
      )}
    </div>
  );
}

export function Vault() {
  const app = useApp();
  const { items: allItems, vaults, call, settings, sync } = app;
  const [category, setCategory] = useState<Category>("all");
  const [chosenVault, setVault] = useState<VaultScope>("all");
  // A vault that was deleted, here or on another device, falls back to all of them.
  const vault = chosenVault === "all" || chosenVault === "personal" || vaults.some((v) => v.id === chosenVault) ? chosenVault : "all";
  const items = useMemo(() => allItems.filter((i) => inVault(i, vault)), [allItems, vault]);
  const newVaultId = vault === "all" || vault === "personal" ? null : vault;
  const [query, setQuery] = useState("");
  const [sort, setSort] = useState<"title" | "recent">("title");
  const [selected, setSelected] = useState<string | null>(null);
  const [mode, setMode] = useState<Mode>({ kind: "view" });
  const [help, setHelp] = useState(false);
  const [settingsTab, setSettingsTab] = useState("security");
  const searchRef = useRef<HTMLInputElement>(null);

  // Auto-lock after inactivity (R-ACC-5).
  useEffect(() => {
    let timer: ReturnType<typeof setTimeout>;
    const reset = () => {
      clearTimeout(timer);
      timer = setTimeout(() => void call("lock", { reason: "idle" }), settings.autoLockMinutes * 60_000);
    };
    const events = ["pointerdown", "keydown", "mousemove", "wheel", "touchstart"] as const;
    events.forEach((e) => {
      window.addEventListener(e, reset, { passive: true });
    });
    reset();
    return () => {
      clearTimeout(timer);
      events.forEach((e) => {
        window.removeEventListener(e, reset);
      });
    };
  }, [call, settings.autoLockMinutes]);

  const tags = useMemo(() => [...new Set(items.flatMap((i) => i.tags))].sort(), [items]);
  const [allTags, setAllTags] = useState(false);
  // The chosen tag is always among the few.
  const shownTags = allTags || tags.length <= FEW_TAGS ? tags : tags.filter((t, i) => i < FEW_TAGS || category === `tag:${t}`);
  const visible = useMemo(() => {
    const q = query.trim().toLowerCase().split(/\s+/).filter(Boolean);
    const list = items.filter(
      (i) => inCategory(i, category) && q.every((t) => [i.title, i.subtitle, i.host, ...i.tags].some((f) => f.toLowerCase().includes(t))),
    );
    return list.sort((a, b) => (sort === "title" ? a.title.localeCompare(b.title, undefined, { sensitivity: "base" }) : b.updated_at.localeCompare(a.updated_at)));
  }, [items, category, query, sort]);

  const listView = category !== "attention" && category !== "settings" && category !== "generator";
  const select = useCallback((id: string | null) => {
    setSelected(id);
    setMode({ kind: "view" });
  }, []);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        if (e.defaultPrevented) return; // a dialog or menu took it
        if (mode.kind !== "view") return; // editor handles its own Esc
        if (query !== "") setQuery("");
        return;
      }
      if (((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "f") || (!typing(e) && e.key === "/")) {
        e.preventDefault();
        setCategory((c) => (c === "settings" || c === "attention" || c === "generator" ? "all" : c));
        setTimeout(() => searchRef.current?.focus(), 0);
        return;
      }
      if (typing(e) || e.metaKey || e.ctrlKey || e.altKey) return;
      if (e.key === "L") void call("lock", { reason: "manual" });
      else if (e.key === "?") setHelp(true);
      else if (e.key === "n") setMode({ kind: "new", type: "login" });
      else if (e.key === "e" && selected !== null) setMode({ kind: "edit", id: selected });
      else if (e.key === "ArrowDown" || e.key === "ArrowUp") {
        if (!listView || visible.length === 0) return;
        e.preventDefault();
        const idx = visible.findIndex((i) => i.id === selected);
        const next = e.key === "ArrowDown" ? Math.min(visible.length - 1, idx + 1) : Math.max(0, idx - 1);
        select(visible[next]?.id ?? null);
        document.getElementById(`row-${visible[next]?.id ?? ""}`)?.focus();
      }
    };
    window.addEventListener("keydown", onKey);
    return () => {
      window.removeEventListener("keydown", onKey);
    };
  }, [call, mode.kind, query, selected, visible, listView, select]);

  const phone = usePhone();
  const now = useTick(60_000);
  const attentionCount = (sync?.conflicts ?? 0) + (sync?.failed ?? 0);
  const count = (c: Category) => items.filter((i) => inCategory(i, c)).length;
  const navButton = (id: Category, label: string, icon: React.ReactNode, extra?: React.ReactNode) => (
    <li key={id}>
      <button
        type="button"
        className={`${s.navItem} ${category === id ? s.navActive : ""}`}
        aria-current={category === id ? "page" : undefined}
        data-glide={category === id ? "" : undefined}
        onClick={() => {
          setCategory(id);
          setMode({ kind: "view" });
        }}
        title={label}
      >
        {icon}
        <span className={s.navLabel}>{label}</span>
        {extra}
      </button>
    </li>
  );

  const barButton = (id: Category, label: string, icon: React.ReactNode, active = category === id) => (
    <button
      type="button"
      className={s.barItem}
      aria-current={active ? "page" : undefined}
      data-glide={active ? "" : undefined}
      onClick={() => {
        setCategory(id);
        setMode({ kind: "view" });
        setSelected(null);
      }}
    >
      {icon}
      {label}
    </button>
  );

  let main: React.ReactNode;
  if (category === "settings") main = <SettingsPage tab={settingsTab} onTab={setSettingsTab} />;
  else if (category === "attention") main = <Attention />;
  else if (category === "generator") main = <GeneratorPage />;
  else if (mode.kind === "new") main = <ItemEditor type={mode.type} id={null} vaultId={newVaultId} onDone={(id) => { setMode({ kind: "view" }); if (id !== null) setSelected(id); }} />;
  else if (mode.kind === "edit") main = <ItemEditor type={null} id={mode.id} vaultId={null} onDone={() => setMode({ kind: "view" })} />;
  else if (selected !== null && allItems.some((i) => i.id === selected))
    main = <ItemDetail key={selected} id={selected} onEdit={() => setMode({ kind: "edit", id: selected })} onDeleted={() => setSelected(null)} onBack={() => setSelected(null)} />;
  else if (allItems.length === 0)
    main = (
      <EmptyState title="Your vault is empty" art={emptyArt}>
        <p>Add your first login, or import an SSH key.</p>
        <div style={{ display: "flex", gap: "var(--space-2)" }}>
          <Button variant="primary" onClick={() => setMode({ kind: "new", type: "login" })}>
            New login
          </Button>
          <Button onClick={() => setMode({ kind: "new", type: "ssh_key" })}>Import an SSH key</Button>
        </div>
      </EmptyState>
    );
  else
    main = (
      <Overview
        items={items}
        scope={vault === "all" ? "All vaults" : (vaults.find((v) => v.id === vault)?.name ?? PERSONAL)}
        now={now}
        attention={attentionCount}
        onKind={setCategory}
        onAttention={() => setCategory("attention")}
        onOpen={select}
        onNew={() => setMode({ kind: "new", type: "login" })}
        onGenerator={() => setCategory("generator")}
      />
    );

  const showDetail = mode.kind !== "view" || selected !== null || !listView;
  return (
    <div className={s.shell} data-view={showDetail ? "detail" : "list"} data-page={listView ? undefined : ""}>
      <nav className={s.sidebar} aria-label="Vault">
        <div className={s.sideHeader}>
          <span className={s.brand}>
            <BrandMark size={22} /> <span className={s.brandText}><Wordmark /></span>
          </span>
          <IconButton label="Lock now (Shift+L)" onClick={() => void call("lock", { reason: "manual" })}>
            <LockIcon size={16} />
          </IconButton>
        </div>
        <VaultSwitcher vault={vault} onChange={setVault} />
        <ul className={s.nav}>
          <Glide as="li" />
          {NAV.map((n) => navButton(n.id, n.label, n.icon, <span className={s.navCount}>{count(n.id)}</span>))}
          {attentionCount > 0 && navButton("attention", "Needs attention", <WarningIcon size={16} className={s.attention} />, <span className={s.navCount}>{attentionCount}</span>)}
          <li className={s.navSection}>Tools</li>
          {navButton("generator", "Password generator", <GenerateIcon size={16} />)}
          {tags.length > 0 && <li className={s.navSection}>Tags</li>}
          {shownTags.map((t) => navButton(`tag:${t}`, t, <TagIcon size={16} />, <span className={s.navCount}>{count(`tag:${t}`)}</span>))}
          {tags.length > FEW_TAGS && (
            <li>
              <button type="button" className={`${s.navItem ?? ""} ${s.moreTags ?? ""}`} aria-expanded={allTags} onClick={() => setAllTags((v) => !v)}>
                {allTags ? "Show fewer" : `Show all ${String(tags.length)} tags`}
              </button>
            </li>
          )}
        </ul>
        <div className={s.sideFooter}>
          <SyncIndicator />
          <ul className={s.nav} style={{ padding: 0 }}>
            <Glide as="li" />
            {navButton("settings", "Settings", <SettingsIcon size={16} />)}
          </ul>
        </div>
      </nav>
      <section className={s.listPane} aria-label="Items">
        <div className={s.listHeader}>
          <div className={s.searchRow}>
            <input
              ref={searchRef}
              className={`${css.input ?? ""} ${s.search ?? ""}`}
              type="search"
              placeholder={phone ? "Search vault" : "Search vault ( / )"}
              aria-label="Search vault"
              value={query}
              onChange={(e) => {
                setQuery(e.target.value);
                if (!listView) setCategory("all");
              }}
            />
            <Menu.Root>
              <Menu.Trigger asChild>
                <Button variant="primary" aria-label="New item">
                  <AddIcon size={16} aria-hidden="true" /> New
                </Button>
              </Menu.Trigger>
              <Menu.Portal>
                <Menu.Content className={css.menu} align="end" sideOffset={4}>
                  <Menu.Item className={css.menuItem} onSelect={() => setMode({ kind: "new", type: "login" })}>
                    <LoginIcon size={16} aria-hidden="true" /> Login
                  </Menu.Item>
                  <Menu.Item className={css.menuItem} onSelect={() => setMode({ kind: "new", type: "note" })}>
                    <NoteIcon size={16} aria-hidden="true" /> Secure Note
                  </Menu.Item>
                  <Menu.Item className={css.menuItem} onSelect={() => setMode({ kind: "new", type: "ssh_key" })}>
                    <SshIcon size={16} aria-hidden="true" /> SSH Key
                  </Menu.Item>
                </Menu.Content>
              </Menu.Portal>
            </Menu.Root>
          </div>
          {phone && query === "" && allItems.length > 0 && <TypeCards items={items} chosen={category} onChoose={(k) => setCategory((c) => (c === k ? "all" : k))} />}
          <div className={s.strip}>
            <span>
              {visible.length} item{visible.length === 1 ? "" : "s"}
            </span>
            <select className={s.select} aria-label="Sort" value={sort} onChange={(e) => setSort(e.target.value as "title" | "recent")}>
              <option value="title">Title (A–Z)</option>
              <option value="recent">Recently edited</option>
            </select>
          </div>
        </div>
        <Notices
          onOpen={() => {
            setCategory("settings");
            setSettingsTab("activity");
          }}
        />
        {visible.length === 0 ? (
          <EmptyState title={query !== "" ? `No items match "${query}"` : allItems.length === 0 ? "Nothing here yet" : "No items in this category"} />
        ) : (
          <ul className={s.list} role="listbox" aria-label="Items">
            <Glide as="li" />
            {visible.map((i, idx) => (
                <li key={i.id} role="presentation">
                  <div
                    id={`row-${i.id}`}
                    role="option"
                    aria-selected={selected === i.id}
                    data-glide={selected === i.id ? "" : undefined}
                    tabIndex={selected === i.id || (selected === null && idx === 0) ? 0 : -1}
                    className={`${s.row} ${selected === i.id ? s.rowSelected : ""}`}
                    onClick={() => select(i.id)}
                    onKeyDown={(e) => {
                      if (e.key === "Enter") select(i.id);
                    }}
                  >
                    <TypeTile type={i.type} title={i.title} />
                    <span className={s.rowText}>
                      <span className={s.rowTitle}>{i.title}</span>
                      <span className={s.rowSub}>{i.subtitle}</span>
                    </span>
                    <span className={s.badges}>
                      {i.favorite && <FavoriteIcon size={14} fill="currentColor" aria-label="Favorite" />}
                      {i.pending && <NotSyncedIcon size={14} aria-label="Not synced yet" />}
                      {i.conflict && <WarningIcon size={14} aria-label="Needs attention" color="var(--warn)" />}
                    </span>
                  </div>
                </li>
            ))}
          </ul>
        )}
      </section>
      <main className={s.detailPane} aria-label="Item details">
        {showDetail && listView && mode.kind === "view" && (
          <div className={s.mobileOnly} style={{ padding: "var(--space-2)" }}>
            <Button
              variant="ghost"
              onClick={() => {
                setSelected(null);
                setMode({ kind: "view" });
              }}
            >
              <BackIcon size={16} aria-hidden="true" /> Back
            </Button>
          </div>
        )}
        {main}
      </main>
      {phone && mode.kind === "view" && (
        <nav className={s.bar} aria-label="Vault">
          <div className={s.barItems}>
            <Glide className={s.barThumb} />
            {barButton("all", "Vault", <LoginIcon size={20} aria-hidden="true" />, listView)}
            {barButton("generator", "Generator", <GenerateIcon size={20} aria-hidden="true" />)}
            {attentionCount > 0 && barButton("attention", "Attention", <WarningIcon size={20} aria-hidden="true" className={s.attention} />)}
            {barButton("settings", "Settings", <SettingsIcon size={20} aria-hidden="true" />)}
          </div>
          <button type="button" className={s.barLock} aria-label="Lock now" title="Lock now" onClick={() => void call("lock", { reason: "manual" })}>
            <LockIcon size={20} aria-hidden="true" />
          </button>
        </nav>
      )}
      <Modal open={help} onOpenChange={setHelp} title="Keyboard shortcuts">
        <table className={s.table}>
          <tbody>
            {[
              ["/ or Ctrl/⌘+F", "Search"],
              ["↑ ↓ Enter", "Move in the list, open"],
              ["n", "New item"],
              ["e", "Edit item"],
              ["c / u / t", "Copy password / username / one-time code"],
              ["r", "Reveal or hide the password"],
              ["f", "Toggle favorite"],
              ["Shift+L", "Lock now"],
              ["Ctrl/⌘+Enter", "Save (while editing)"],
              ["Esc", "Cancel, close, clear search"],
            ].map(([k, d]) => (
              <tr key={k}>
                <td>
                  <kbd className={css.kbd}>{k}</kbd>
                </td>
                <td>{d}</td>
              </tr>
            ))}
          </tbody>
        </table>
        <Actions>
          <Button onClick={() => setHelp(false)}>Close</Button>
        </Actions>
      </Modal>
    </div>
  );
}
