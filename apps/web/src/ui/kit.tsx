/** urkey UI building blocks (design-principles §3; Radix primitives with our own styling, D-16). */
import * as Dialog from "@radix-ui/react-dialog";
import * as Switch from "@radix-ui/react-switch";
import { createContext, forwardRef, useCallback, useContext, useEffect, useId, useRef, useState, type ButtonHTMLAttributes, type CSSProperties, type InputHTMLAttributes, type KeyboardEvent, type ReactNode } from "react";
import { useApp } from "../app/context";
import { Glide } from "./Glide";
import { CopyIcon, DoneIcon, ErrorIcon, HideIcon, InfoIcon, LoginIcon, NoteIcon, ShowIcon, SshIcon, SuccessIcon, WarningIcon } from "./icons";
import { letterTint, tileLetter } from "./letter";
import s from "./ui.module.css";

type BtnProps = ButtonHTMLAttributes<HTMLButtonElement> & { variant?: "primary" | "danger" | "ghost" | "default" };

export const Button = forwardRef<HTMLButtonElement, BtnProps>(function Button({ variant = "default", className, ...rest }, ref) {
  const v = variant === "default" ? "" : s[variant];
  return <button ref={ref} type="button" className={[s.button, v, className].filter(Boolean).join(" ")} {...rest} />;
});

/** The UrKey mark (shield with keyhole) in its navy tile (docs/ux/brand.md §2). Decorative. */
export function BrandMark({ size }: { size: number }) {
  return <img className={s.brandMark} src="/apple-touch-icon.png" alt="" width={size} height={size} draggable={false} />;
}

/** The UrKey wordmark: "Ur" in the text colour, "Key" in the accent, like the logo. */
export function Wordmark() {
  return (
    <span className={s.wordmark}>
      Ur<span className={s.wordmarkKey}>Key</span>
    </span>
  );
}

export function IconButton({ label, floating = false, children, ...rest }: ButtonHTMLAttributes<HTMLButtonElement> & { label: string; /** It stands on the page, not in a card. */ floating?: boolean }) {
  return (
    <button type="button" className={floating ? `${s.iconButton ?? ""} ${s.floating ?? ""}` : s.iconButton} aria-label={label} title={label} {...rest}>
      {children}
    </button>
  );
}

type FieldProps = InputHTMLAttributes<HTMLInputElement> & { label: string; hint?: string; error?: string | null; mono?: boolean };

export const TextField = forwardRef<HTMLInputElement, FieldProps>(function TextField({ label, hint, error, mono, className, ...rest }, ref) {
  const id = useId();
  return (
    <div className={s.field}>
      <label className={s.label} htmlFor={id}>
        {label}
      </label>
      <input ref={ref} id={id} className={[s.input, mono === true ? s.mono : "", className].filter(Boolean).join(" ")} aria-invalid={error ? true : undefined} {...rest} />
      {hint !== undefined && <span className={s.hint}>{hint}</span>}
      {error && (
        <span className={s.error} role="alert">
          {error}
        </span>
      )}
    </div>
  );
});

/** Password input with a show/hide toggle. */
export function PasswordField(props: FieldProps & { after?: ReactNode }) {
  const [shown, setShown] = useState(false);
  const id = useId();
  const { label, hint, error, after, ...rest } = props;
  const spoken = /Key\b/.test(label) ? label : label.toLowerCase(); // "Show Secret Key", "Show master password"
  return (
    <div className={s.field}>
      <label className={s.label} htmlFor={id}>
        {label}
      </label>
      <div className={s.inputRow}>
        <input id={id} className={`${s.input} ${s.mono}`} type={shown ? "text" : "password"} autoComplete="off" spellCheck={false} {...rest} />
        <IconButton label={`${shown ? "Hide" : "Show"} ${spoken}`} onClick={() => setShown((v) => !v)}>
          {shown ? <HideIcon size={16} /> : <ShowIcon size={16} />}
        </IconButton>
        {after}
      </div>
      {hint !== undefined && <span className={s.hint}>{hint}</span>}
      {error && (
        <span className={s.error} role="alert">
          {error}
        </span>
      )}
    </div>
  );
}

/** Local strength estimate (no data leaves the device). */
export function estimateStrength(pw: string): { bits: number; label: string; color: string } {
  let pool = 0;
  if (/[a-z]/.test(pw)) pool += 26;
  if (/[A-Z]/.test(pw)) pool += 26;
  if (/[0-9]/.test(pw)) pool += 10;
  if (/[^A-Za-z0-9]/.test(pw)) pool += 33;
  const unique = new Set(pw).size;
  let bits = pool === 0 ? 0 : Math.min(pw.length, unique * 1.5) * Math.log2(pool);
  if (/^(.)\1+$/.test(pw) || /(password|qwerty|123456|letmein)/i.test(pw)) bits = Math.min(bits, 20);
  if (bits < 40) return { bits, label: "Weak", color: "var(--danger)" };
  if (bits < 60) return { bits, label: "Fair", color: "var(--warn)" };
  if (bits < 80) return { bits, label: "Good", color: "var(--accent)" };
  return { bits, label: "Strong", color: "var(--ok)" };
}

export function StrengthMeter({ password }: { password: string }) {
  if (password === "") return null;
  const { bits, label, color } = estimateStrength(password);
  return (
    <div aria-live="polite">
      <div className={s.meter}>
        <div className={s.meterFill} style={{ width: `${String(Math.min(100, bits))}%`, background: color }} />
      </div>
      <span className={s.hint}>Strength: {label} (estimated on this device)</span>
    </div>
  );
}

export function typeColor(type: string): string {
  return type === "login" ? "var(--type-login)" : type === "note" ? "var(--type-note)" : type === "ssh_key" ? "var(--type-ssh)" : "var(--type-unknown)";
}

export function TypeTile({ type, title }: { type: string; title: string }) {
  const letter = type === "login" ? tileLetter(title) : null;
  const icon = type === "note" ? <NoteIcon size={18} /> : type === "ssh_key" ? <SshIcon size={18} /> : type === "login" ? (letter ?? <LoginIcon size={18} />) : <ErrorIcon size={18} />;
  return (
    <span className={s.tile} style={{ background: letter === null ? typeColor(type) : letterTint(title) }} aria-hidden="true">
      {icon}
    </span>
  );
}

/** Revealed passwords: digits and symbols coloured differently from letters (§3.4). */
export function PasswordText({ value, roll = false }: { value: string; /** New characters come up from below: the generator. */ roll?: boolean }) {
  const chars = Array.from(value).map((c, i) => (
    <span key={roll ? `${String(i)}${c}` : i} className={[roll ? "roll" : "", /[0-9]/.test(c) ? s.digit : /[A-Za-z]/.test(c) ? "" : s.symbol].filter(Boolean).join(" ") || undefined}>
      {c}
    </span>
  ));
  return <span className={s.mono}>{chars}</span>;
}

/** A passphrase: a line ends between two words, never inside one. */
export function PassphraseText({ value }: { value: string }) {
  return (
    <span className={s.mono}>
      {(value.match(/[A-Za-z]+[^A-Za-z]*|[^A-Za-z]+/g) ?? []).map((word, n) => (
        <span key={n} style={{ display: "inline-block" }}>
          {Array.from(word).map((c, i) => (
            <span key={`${String(i)}${c}`} className={["roll", /[A-Za-z]/.test(c) ? "" : s.symbol].filter(Boolean).join(" ")}>
              {c}
            </span>
          ))}
        </span>
      ))}
    </span>
  );
}

/** What to say after a copy. The limit of browsers is told once per session. */
export function copiedText(label: string): string {
  const noted = sessionStorage.getItem("urkey-clipboard-note") === "1";
  sessionStorage.setItem("urkey-clipboard-note", "1");
  return noted ? `${label} copied` : `${label} copied. Your browser can't clear the clipboard automatically.`;
}

type CopyMark = { /** The field that is lit, and its words; they stay while they fade. */ key: string; text: string; on: boolean };

/** One lit field of a page: it never holds the value. `show` lights a field, which fades by itself. */
export function useCopyMark(): { mark: CopyMark | null; show: (key: string, text: string) => void; clear: () => void } {
  const [mark, setMark] = useState<CopyMark | null>(null);
  useEffect(() => {
    if (mark?.on !== true) return;
    const t = setTimeout(() => setMark({ ...mark, on: false }), mark.text.length > 40 ? 4000 : 1800);
    return () => {
      clearTimeout(t);
    };
  }, [mark]);
  const show = useCallback((key: string, text: string) => setMark({ key, text, on: true }), []);
  const clear = useCallback(() => setMark(null), []);
  return { mark, show, clear };
}

const LightUp = createContext<((text: string) => void) | null>(null);

/** A field whose copy button lights it up instead of showing a message (design-principles §3.5). */
export function Copyable({ id, copy, className, plain = false, children }: { id: string; copy: ReturnType<typeof useCopyMark>; className?: string | undefined; /** A part of it lights up instead (the generator). */ plain?: boolean; children: ReactNode }) {
  const { mark, show } = copy;
  const light = useCallback((text: string) => show(id, text), [id, show]);
  return (
    <div className={[plain ? "" : s.lit, !plain && mark?.key === id && mark.on ? s.litOn : "", className].filter(Boolean).join(" ")}>
      <LightUp.Provider value={light}>{children}</LightUp.Provider>
    </div>
  );
}

/** The label of a `Copyable`. Screen readers hear the words when they come. */
export function CopyLabel({ id, copy, children, className }: { id: string; copy: ReturnType<typeof useCopyMark>; children: ReactNode; className?: string | undefined }) {
  const mine = copy.mark?.key === id ? copy.mark : null;
  return (
    <span className={[s.copyLabel, mine?.on === true ? s.copied : "", className].filter(Boolean).join(" ")}>
      <span>{children}</span>
      <span role="status">{mine?.text ?? ""}</span>
    </span>
  );
}

/** Copy with feedback (design-principles §3.5). The value is fetched only when copying. */
export function CopyButton({ label, getValue, text }: { label: string; getValue: () => Promise<string>; /** The main button of its panel, with this word. */ text?: string }) {
  const { toast } = useApp();
  const light = useContext(LightUp);
  const [done, setDone] = useState(false);
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(await getValue());
      setDone(true);
      setTimeout(() => {
        setDone(false);
      }, 1800);
      const said = copiedText(label);
      if (light === null) toast(said, "ok");
      else light(said);
    } catch {
      toast("Couldn't copy to the clipboard.", "error");
    }
  };
  const icon = (
    <span key={String(done)} className={`${s.swap ?? ""} ${done && text === undefined ? (s.swapOk ?? "") : ""}`} aria-hidden="true">
      {done ? <DoneIcon size={16} /> : <CopyIcon size={16} />}
    </span>
  );
  if (text !== undefined)
    return (
      <Button variant="primary" className={s.wide} onClick={() => void copy()}>
        {icon} {text}
      </Button>
    );
  return (
    <IconButton label={`Copy ${label.toLowerCase()}`} onClick={() => void copy()}>
      {icon}
    </IconButton>
  );
}

export function EmptyState({ title, art, children }: { title: string; /** One of our pictures (brand.md §5): decoration. */ art?: string; children?: ReactNode }) {
  return (
    <div className={s.empty}>
      {art !== undefined && <img className={s.emptyArt} src={art} alt="" width={168} height={168} draggable={false} />}
      <h2 className={s.emptyTitle}>{title}</h2>
      {children}
    </div>
  );
}

export function Banner({ tone, children }: { tone: "info" | "warn" | "danger" | "ok"; children: ReactNode }) {
  const cls = { info: s.bannerInfo, warn: s.bannerWarn, danger: s.bannerDanger, ok: s.bannerOk }[tone];
  const Icon = { info: InfoIcon, warn: WarningIcon, danger: ErrorIcon, ok: SuccessIcon }[tone];
  return (
    <div className={`${s.banner} ${cls ?? ""}`} role={tone === "danger" ? "alert" : "status"}>
      <Icon size={16} className={s.bannerIcon} aria-hidden="true" />
      <div className={s.bannerBody}>{children}</div>
    </div>
  );
}

/** A form or information in a dialog. The first field gets the focus; Escape and a click outside cancel. */
export function Modal({ open, onOpenChange, title, description, children }: { open: boolean; onOpenChange: (o: boolean) => void; title: string; description?: string; children: ReactNode }) {
  return (
    <Dialog.Root open={open} onOpenChange={onOpenChange}>
      <Dialog.Portal>
        <Dialog.Overlay className={s.overlay} />
        <Dialog.Content className={s.dialog} aria-describedby={description === undefined ? undefined : "dialog-desc"}>
          <Dialog.Title className={s.dialogTitle}>{title}</Dialog.Title>
          {description !== undefined && (
            <Dialog.Description id="dialog-desc" className={s.dialogText}>
              {description}
            </Dialog.Description>
          )}
          {children}
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}

/**
 * The one pattern of a confirmation (docs/ux/ui-language.md §3): a question, what is lost, Cancel, and a button that names the
 * action. `safe` is for actions that destroy nothing. When something is destroyed, Cancel has the focus.
 */
export function ConfirmDialog({ open, title, description, confirm, busyLabel, busy = false, safe = false, cancel = "Cancel", onConfirm, onCancel }: {
  open: boolean;
  title: string;
  description: string;
  confirm: string;
  busyLabel?: string;
  busy?: boolean;
  safe?: boolean;
  cancel?: string;
  onConfirm: () => void;
  onCancel: () => void;
}) {
  const cancelRef = useRef<HTMLButtonElement>(null);
  const confirmRef = useRef<HTMLButtonElement>(null);
  return (
    <Dialog.Root open={open} onOpenChange={(o) => !o && onCancel()}>
      <Dialog.Portal>
        <Dialog.Overlay className={s.overlay} />
        <Dialog.Content
          role="alertdialog"
          className={s.dialog}
          onOpenAutoFocus={(e) => {
            e.preventDefault();
            (safe ? confirmRef : cancelRef).current?.focus();
          }}
        >
          <Dialog.Title className={s.dialogTitle}>{title}</Dialog.Title>
          <Dialog.Description className={s.dialogText}>{description}</Dialog.Description>
          <Actions>
            <Button ref={cancelRef} onClick={onCancel}>
              {cancel}
            </Button>
            <Button ref={confirmRef} variant={safe ? "primary" : "danger"} disabled={busy} onClick={onConfirm}>
              {busy ? (busyLabel ?? confirm) : confirm}
            </Button>
          </Actions>
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}

export function Actions({ children }: { children: ReactNode }) {
  return <div className={s.actions}>{children}</div>;
}

export function Toggle({ checked, onChange, label }: { checked: boolean; onChange: (v: boolean) => void; label: string }) {
  return (
    <Switch.Root className={s.switchRoot} checked={checked} onCheckedChange={onChange} aria-label={label}>
      <Switch.Thumb className={s.switchThumb} />
    </Switch.Root>
  );
}

/** An option on a pill of its own. */
export function CheckPill({ checked, onChange, label }: { checked: boolean; onChange: (v: boolean) => void; label: string }) {
  return (
    <label className={s.check}>
      <input type="checkbox" checked={checked} onChange={(e) => onChange(e.target.checked)} />
      {label}
    </label>
  );
}

/** One of a few views (a segmented control). The thumb slides to the chosen one; the arrow keys move between them. */
export function Tabs<T extends string>({ items, value, onChange, label }: { items: readonly { id: T; label: string; icon?: ReactNode }[]; value: T; onChange: (id: T) => void; label: string }) {
  const move = (e: KeyboardEvent<HTMLDivElement>) => {
    const step = e.key === "ArrowRight" ? 1 : e.key === "ArrowLeft" ? -1 : 0;
    if (step === 0) return;
    e.preventDefault();
    const i = (items.findIndex((t) => t.id === value) + step + items.length) % items.length;
    const next = items[i];
    if (next === undefined) return;
    onChange(next.id);
    e.currentTarget.querySelectorAll<HTMLElement>("[role=tab]")[i]?.focus();
  };
  return (
    <div className={s.tabs} role="tablist" aria-label={label} onKeyDown={move}>
      <Glide className={s.tabThumb} />
      {items.map((t) => (
        <button key={t.id} type="button" role="tab" aria-selected={value === t.id} data-glide={value === t.id ? "" : undefined} tabIndex={value === t.id ? 0 : -1} className={s.tab} onClick={() => onChange(t.id)}>
          {t.icon}
          {t.label}
        </button>
      ))}
    </div>
  );
}

/** The steps of a setup, with the current one named for screen readers. `current` counts from 0. */
export function Steps({ labels, current }: { labels: readonly string[]; current: number }) {
  return (
    <ol className={s.steps} aria-label={`Step ${String(current + 1)} of ${String(labels.length)}`}>
      {labels.map((l, i) => (
        <li key={l} aria-current={i === current ? "step" : undefined} className={i < current ? s.stepDone : undefined}>
          <span className={s.stepDot} aria-hidden="true">
            {i < current ? <DoneIcon size={14} /> : i + 1}
          </span>
          {l}
        </li>
      ))}
    </ol>
  );
}

export function Slider({ label, value, min, max, onChange }: { label: string; value: number; min: number; max: number; onChange: (v: number) => void }) {
  const filled = { "--p": `${String(((value - min) / (max - min)) * 100)}%` } as CSSProperties;
  return <input className={s.slider} style={filled} type="range" min={min} max={max} value={value} onChange={(e) => onChange(Number(e.target.value))} aria-label={label} />;
}

export function Toasts() {
  const { toasts, dismiss } = useApp();
  return (
    <div className={s.toasts} aria-live="polite" role="status">
      {toasts.map((t) => (
        <div key={t.id} className={`${s.toast} ${t.tone === "error" ? s.toastError : ""}`}>
          {t.tone === "ok" ? <SuccessIcon size={18} aria-hidden="true" /> : t.tone === "error" ? <ErrorIcon size={18} aria-hidden="true" /> : null}
          <span>{t.text}</span>
          {t.action !== undefined && (
            <button
              type="button"
              className={s.toastAction}
              onClick={() => {
                t.action?.run();
                dismiss(t.id);
              }}
            >
              {t.action.label}
            </button>
          )}
        </div>
      ))}
    </div>
  );
}

/** Re-renders every second (TOTP countdowns, relative times). */
export function useTick(ms = 1000): number {
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    const t = setInterval(() => {
      setNow(Date.now());
    }, ms);
    return () => {
      clearInterval(t);
    };
  }, [ms]);
  return now;
}

export const css = s;
