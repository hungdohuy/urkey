/**
 * What the right side shows while no item is open (screens.md §3.6): how many items there are, what needs attention and the
 * last edited ones. Summary data only, the same that the list shows; nothing is decrypted for it.
 */
import type { ItemSummary } from "../core/protocol";
import { AddIcon, GenerateIcon, LoginIcon, NoteIcon, OpensIcon, SshIcon, WarningIcon } from "../ui/icons";
import { Button, TypeTile, css, typeColor } from "../ui/kit";
import s from "./vault.module.css";

type Kind = "login" | "note" | "ssh_key";
const KINDS: { id: Kind; label: string; icon: React.ReactNode }[] = [
  { id: "login", label: "Logins", icon: <LoginIcon size={20} aria-hidden="true" /> },
  { id: "note", label: "Secure Notes", icon: <NoteIcon size={20} aria-hidden="true" /> },
  { id: "ssh_key", label: "SSH Keys", icon: <SshIcon size={20} aria-hidden="true" /> },
];

/** One card for each type. `chosen` makes them a filter (phones, which have no sidebar). */
export function TypeCards({ items, chosen, onChoose }: { items: ItemSummary[]; chosen?: string; onChoose: (kind: Kind) => void }) {
  return (
    <div className={`${s.kinds ?? ""} ${chosen === undefined ? "" : (s.kindsSmall ?? "")}`}>
      {KINDS.map((k) => (
        <button key={k.id} type="button" className={s.kind} aria-pressed={chosen === undefined ? undefined : chosen === k.id} onClick={() => onChoose(k.id)}>
          <span className={s.kindIcon} style={{ background: typeColor(k.id) }}>
            {k.icon}
          </span>
          <strong>{items.filter((i) => i.type === k.id).length}</strong>
          <span>{k.label}</span>
        </button>
      ))}
    </div>
  );
}

const relative = new Intl.RelativeTimeFormat(undefined, { style: "narrow", numeric: "auto" });
/** "5 min. ago", "2 days ago"; empty for a date that can't be read. */
export function ago(iso: string, now: number): string {
  const seconds = (Date.parse(iso) - now) / 1000;
  if (Number.isNaN(seconds)) return "";
  for (const [unit, size] of [["year", 31_536_000], ["month", 2_592_000], ["day", 86_400], ["hour", 3600], ["minute", 60]] as const)
    if (Math.abs(seconds) >= size) return relative.format(Math.trunc(seconds / size), unit);
  return "just now";
}

export function Overview({ items, scope, now, attention, onKind, onAttention, onOpen, onNew, onGenerator }: {
  items: ItemSummary[];
  /** The name of the vault that is shown. */
  scope: string;
  now: number;
  attention: number;
  onKind: (kind: Kind) => void;
  onAttention: () => void;
  onOpen: (id: string) => void;
  onNew: () => void;
  onGenerator: () => void;
}) {
  const recent = [...items].sort((a, b) => b.updated_at.localeCompare(a.updated_at)).slice(0, 4);
  return (
    <div className={s.overview}>
      <h1 className={s.total}>
        <strong>{items.length}</strong> item{items.length === 1 ? "" : "s"} in {scope}
      </h1>
      <TypeCards items={items} onChoose={onKind} />
      {attention > 0 && (
        <button type="button" className={s.attentionCard} onClick={onAttention}>
          <WarningIcon size={18} className={s.attention} aria-hidden="true" />
          <span>Needs attention ({attention})</span>
          <OpensIcon size={16} aria-hidden="true" />
        </button>
      )}
      {recent.length > 0 && (
        <section className={s.recent} aria-labelledby="recent-title">
          <h2 id="recent-title" className={s.strip}>
            Recently edited
          </h2>
          {recent.map((i) => (
            <button key={i.id} type="button" className={s.recentRow} onClick={() => onOpen(i.id)}>
              <TypeTile type={i.type} title={i.title} />
              <span className={s.rowTitle}>{i.title}</span>
              <span className={s.meta}>{ago(i.updated_at, now)}</span>
            </button>
          ))}
        </section>
      )}
      <div className={s.overviewActions}>
        <Button onClick={onNew}>
          <AddIcon size={16} aria-hidden="true" /> New login
        </Button>
        <Button onClick={onGenerator}>
          <GenerateIcon size={16} aria-hidden="true" /> Generator
        </Button>
        <span className={s.meta}>
          Press <kbd className={css.kbd}>?</kbd> for keyboard shortcuts
        </span>
      </div>
    </div>
  );
}
