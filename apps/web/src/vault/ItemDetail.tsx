/** Item detail (ux/screens.md §3.8): field rows with copy/reveal, live TOTP, delete with undo. */
import * as Menu from "@radix-ui/react-dropdown-menu";
import { Fragment, useCallback, useEffect, useState } from "react";
import { errorText, useApp } from "../app/context";
import type { ItemBody, TotpCode } from "../core/protocol";
import { DeleteIcon, EditIcon, FavoriteIcon, HideIcon, MoreIcon, OpenWebsiteIcon, ShowIcon } from "../ui/icons";
import { Banner, Button, ConfirmDialog, Copyable, CopyButton, CopyLabel, IconButton, PasswordText, StrengthMeter, TypeTile, copiedText, css, useCopyMark, useTick } from "../ui/kit";
import { MoveToVault, PERSONAL } from "./Vaults";
import s from "./vault.module.css";

/** Asked once per session: after that, Undo in the toast is enough (design-principles §3.5). */
let deleteConfirmed = false;

type Fields = Record<string, unknown>;
const TOTP = "One-time code";
const str = (v: unknown) => (typeof v === "string" ? v : "");

const TYPE_NAME: Record<string, string> = { login: "Login", note: "Secure Note", ssh_key: "SSH Key" };

type Copying = ReturnType<typeof useCopyMark>;

/** The label above, the value, the buttons at the end. The row lights up when its value is copied; `mark` names it. */
function Row({ label, mark = label, copying, children, actions }: { label: string; mark?: string; copying: Copying; children: React.ReactNode; actions?: React.ReactNode }) {
  return (
    <Copyable id={mark} copy={copying} className={s.fieldRow}>
      <div className={s.fieldText}>
        <CopyLabel id={mark} copy={copying} className={s.fieldLabel}>
          {label}
        </CopyLabel>
        <div className={s.fieldValue}>{children}</div>
      </div>
      <span className={s.fieldActions}>{actions}</span>
    </Copyable>
  );
}

/** The host of a web address stands out, as in an address bar: it is what tells a real site from a fake one. */
function WebAddress({ url }: { url: string }) {
  const start = /^https?:\/\//i.exec(url)?.[0].length ?? 0;
  if (start === 0) return url;
  let host: string;
  try {
    host = new URL(url).host;
  } catch {
    return url;
  }
  const end = start + (/^[^/?#\\]*/.exec(url.slice(start))?.[0].length ?? 0);
  const at = url.slice(0, end).toLowerCase().lastIndexOf(host);
  if (host === "" || at < start) return url;
  return (
    <>
      {url.slice(0, at)}
      <strong className={s.host}>{url.slice(at, at + host.length)}</strong>
      {url.slice(at + host.length)}
    </>
  );
}

/** A concealed value: 8 fixed dots until revealed; re-masks after 30 s, on blur or item change. A private key asks first. */
function Concealed({ id, field, label, copying, shortcut = false }: { id: string; field: string; label: string; copying: Copying; shortcut?: boolean }) {
  const { call, toast } = useApp();
  const [value, setValue] = useState<string | null>(null);
  const [asking, setAsking] = useState(false);
  useEffect(() => {
    if (value === null) return;
    const t = setTimeout(() => {
      setValue(null);
    }, 30_000);
    const hide = () => {
      setValue(null);
    };
    window.addEventListener("blur", hide);
    return () => {
      clearTimeout(t);
      window.removeEventListener("blur", hide);
    };
  }, [value]);
  const reveal = useCallback(async () => {
    setAsking(false);
    try {
      setValue(await call("reveal", { id, field }));
    } catch (e) {
      toast(errorText(e), "error");
    }
  }, [call, field, id, toast]);
  const toggle = useCallback(async () => {
    if (value !== null) setValue(null);
    else if (field === "private_key") setAsking(true);
    else await reveal();
  }, [field, reveal, value]);
  useEffect(() => {
    if (!shortcut) return;
    const onKey = (e: KeyboardEvent) => {
      const t = e.target as HTMLElement | null;
      if (t !== null && (t.tagName === "INPUT" || t.tagName === "TEXTAREA")) return;
      if (e.key === "r" && !e.metaKey && !e.ctrlKey && !e.altKey) void toggle();
    };
    window.addEventListener("keydown", onKey);
    return () => {
      window.removeEventListener("keydown", onKey);
    };
  }, [shortcut, toggle]);
  return (
    <Row
      label={label}
      mark={field === "password" ? label : field}
      copying={copying}
      actions={
        <>
          <IconButton label={value === null ? `Reveal ${label.toLowerCase()}` : `Hide ${label.toLowerCase()}`} onClick={() => void toggle()}>
            {value === null ? <ShowIcon size={16} /> : <HideIcon size={16} />}
          </IconButton>
          <CopyButton label={label} getValue={() => call("reveal", { id, field })} />
        </>
      }
    >
      {value === null ? (
        <span className={css.mono} aria-label={`${label}, hidden`}>
          ••••••••
        </span>
      ) : field === "private_key" ? (
        <pre className={css.mono} style={{ margin: 0, whiteSpace: "pre-wrap", fontSize: "var(--text-xs)" }}>
          {value}
        </pre>
      ) : (
        <>
          <PasswordText value={value} />
          {field === "password" && (
            <div className={s.fieldStrength}>
              <StrengthMeter password={value} />
            </div>
          )}
        </>
      )}
      <ConfirmDialog
        open={asking}
        safe
        title="Reveal the private key?"
        description="Anyone who can see your screen can read it."
        confirm="Reveal private key"
        onConfirm={() => void reveal()}
        onCancel={() => setAsking(false)}
      />
    </Row>
  );
}

/** The code as large tiles on the page itself, one for each digit; only the digits that change roll. */
function Totp({ id, copying }: { id: string; copying: Copying }) {
  const { call } = useApp();
  const now = useTick();
  const [code, setCode] = useState<TotpCode | null>(null);
  useEffect(() => {
    let live = true;
    void call("totp", { id }).then((c) => {
      if (live) setCode(c);
    });
    return () => {
      live = false;
    };
  }, [call, id, now]);
  if (code === null) return null;
  const frac = code.seconds_remaining / code.period;
  const warn = code.seconds_remaining <= 5;
  const digits = Array.from(code.code);
  return (
    <Copyable id={TOTP} copy={copying} className={s.totpBlock}>
      <CopyLabel id={TOTP} copy={copying} className={s.fieldLabel}>
        One-time code
      </CopyLabel>
      <div className={s.totpLine}>
        <span className={`${s.totp ?? ""} ${warn ? (s.totpWarn ?? "") : ""}`} data-testid="totp-code">
          {digits.map((d, i) => (
            <Fragment key={i}>
              {i === digits.length / 2 && <span className={s.totpGap}> </span>}
              <span className={s.totpDigit}>
                <span key={d} className="roll">
                  {d}
                </span>
              </span>
            </Fragment>
          ))}
        </span>
        <span className={s.totpEnd}>
          <svg className={s.ring} viewBox="0 0 34 34" role="img" aria-label={`${String(code.seconds_remaining)} seconds left`}>
            <circle cx="17" cy="17" r="14" fill="none" stroke="var(--fill)" strokeWidth="3" />
            <circle className={s.ringPart} cx="17" cy="17" r="14" fill="none" stroke={warn ? "var(--warn)" : "var(--accent)"} strokeWidth="3" strokeLinecap="round" strokeDasharray={`${String(88 * frac)} 88`} transform="rotate(-90 17 17)" />
            <text className={s.ringText} x="17" y="20.5" textAnchor="middle" aria-hidden="true">
              {code.seconds_remaining}
            </text>
          </svg>
          <CopyButton label={TOTP} getValue={async () => (await call("totp", { id })).code} />
        </span>
      </div>
    </Copyable>
  );
}

export function ItemDetail({ id, onEdit, onDeleted }: { id: string; onEdit: () => void; onDeleted: () => void; onBack: () => void }) {
  const { call, toast, items, vaults } = useApp();
  const copying = useCopyMark();
  const light = copying.show;
  const [item, setItem] = useState<ItemBody | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const summary = items.find((i) => i.id === id);

  useEffect(() => {
    let live = true;
    call("getItem", { id })
      .then((it) => {
        if (live) setItem(it);
      })
      .catch((e: unknown) => {
        if (live) setError(errorText(e));
      });
    return () => {
      live = false;
    };
  }, [call, id, summary?.updated_at, summary?.pending]);

  const copy = useCallback(
    async (field: string, label: string, viaTotp = false) => {
      try {
        const value = viaTotp ? (await call("totp", { id })).code : await call("reveal", { id, field });
        await navigator.clipboard.writeText(value);
        light(label, copiedText(label));
      } catch (e) {
        toast(errorText(e), "error");
      }
    },
    [call, id, light, toast],
  );

  const toggleFavorite = useCallback(async () => {
    try {
      const full = await call("getItemForEdit", { id });
      await call("saveItem", { id, item: { ...full, favorite: full.favorite !== true } });
    } catch (e) {
      toast(errorText(e), "error");
    }
  }, [call, id, toast]);

  const doDelete = useCallback(async () => {
    setConfirmDelete(false);
    deleteConfirmed = true;
    try {
      const full = item?.editable === true ? await call("getItemForEdit", { id }) : null;
      await call("deleteItem", { id });
      onDeleted();
      toast("Item deleted", "info", full === null ? undefined : { label: "Undo", run: () => void call("saveItem", { id, item: full }) });
    } catch (e) {
      toast(errorText(e), "error");
    }
  }, [call, id, item, onDeleted, toast]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const t = e.target as HTMLElement | null;
      if (t !== null && (t.tagName === "INPUT" || t.tagName === "TEXTAREA")) return;
      if (e.metaKey || e.ctrlKey || e.altKey || item === null) return;
      const login = item.type === "login";
      if (e.key === "c" && login) void copy("password", "Password");
      else if (e.key === "u" && login) void copy("username", "Username");
      else if (e.key === "t" && login && item.fields["totp"] != null) void copy("", TOTP, true);
      else if (e.key === "f") void toggleFavorite();
    };
    window.addEventListener("keydown", onKey);
    return () => {
      window.removeEventListener("keydown", onKey);
    };
  }, [copy, item, toggleFavorite]);

  if (error !== null) return <div className={s.detail}><Banner tone="danger">{error}</Banner></div>;
  if (item === null) return null;
  const f = item.fields as Fields;
  const urls = (Array.isArray(f["urls"]) ? f["urls"] : []) as { url: string; label?: string }[];
  const custom = item.custom_fields ?? [];
  const history = item.password_history ?? [];
  return (
    <article className={s.detail} aria-labelledby="item-title">
      <header className={s.detailHeader}>
        <TypeTile type={item.type} title={item.title} />
        <div className={s.detailName}>
          <h1 id="item-title" className={s.detailTitle}>
            {item.title}
          </h1>
          <span className={s.detailKind}>
            {TYPE_NAME[item.type] ?? "Item"}
            {vaults.length > 0 ? ` · ${vaults.find((v) => v.id === summary?.vault_id)?.name ?? PERSONAL}` : ""}
          </span>
        </div>
        <IconButton floating label={item.favorite === true ? "Remove from favorites" : "Add to favorites"} onClick={() => void toggleFavorite()}>
          <FavoriteIcon size={18} fill={item.favorite === true ? "currentColor" : "none"} />
        </IconButton>
        {item.editable === true && (
          <Button onClick={onEdit}>
            <EditIcon size={16} aria-hidden="true" /> Edit
          </Button>
        )}
        <Menu.Root>
          <Menu.Trigger asChild>
            <IconButton floating label="More actions">
              <MoreIcon size={18} />
            </IconButton>
          </Menu.Trigger>
          <Menu.Portal>
            <Menu.Content className={css.menu} align="end">
              {item.editable === true && <MoveToVault id={id} vaultId={summary?.vault_id ?? null} />}
              <Menu.Item className={`${css.menuItem} ${css.dangerText}`} onSelect={() => (deleteConfirmed && item.editable === true ? void doDelete() : setConfirmDelete(true))}>
                <DeleteIcon size={16} aria-hidden="true" /> Delete
              </Menu.Item>
            </Menu.Content>
          </Menu.Portal>
        </Menu.Root>
      </header>
      {summary?.conflict === true && <Banner tone="warn">This item was edited on two devices. Resolve it under Needs attention.</Banner>}
      {item.editable !== true && <Banner tone="info">This item was made by a newer version of UrKey. Update to edit it.</Banner>}
      {summary?.pending === true && <span className={s.meta}>Not synced yet</span>}

      {item.type === "login" && (
        <>
          <div className={s.fields}>
            <Row label="Username" copying={copying} actions={<CopyButton label="Username" getValue={() => call("reveal", { id, field: "username" })} />}>
              {str(f["username"]) || <span className={s.meta}>—</span>}
            </Row>
            {f["has_password"] === true && <Concealed key={`${id}:password`} id={id} field="password" label="Password" copying={copying} shortcut />}
          </div>
          {f["totp"] != null && <Totp id={id} copying={copying} />}
          {urls.length > 0 && (
            <div className={s.fields}>
              {urls.map((u, i) => (
                <Row
                  key={i}
                  label={u.label === undefined || u.label === "website" ? "Website" : u.label}
                  mark={`url:${String(i)}`}
                  copying={copying}
                  actions={
                    /^https?:\/\//i.test(u.url) ? (
                      <IconButton label="Open website" onClick={() => window.open(u.url, "_blank", "noopener,noreferrer")}>
                        <OpenWebsiteIcon size={16} />
                      </IconButton>
                    ) : undefined
                  }
                >
                  <WebAddress url={u.url} />
                </Row>
              ))}
            </div>
          )}
        </>
      )}
      {item.type === "ssh_key" && (
        <div className={s.fields}>
          <Row label="Key type" copying={copying}>
            {str(f["key_type"])}
          </Row>
          <Row label="Fingerprint" copying={copying}>
            <span className={css.mono}>{str(f["fingerprint"])}</span>
          </Row>
          <Row label="Public key" copying={copying} actions={<CopyButton label="Public key" getValue={() => Promise.resolve(str(f["public_key"]))} />}>
            <span className={css.mono} style={{ fontSize: "var(--text-xs)" }}>
              {str(f["public_key"])}
            </span>
          </Row>
          <Row label="SSH agent" copying={copying}>
            {(f["agent"] as { enabled?: boolean } | undefined)?.enabled === false ? "Not offered" : "Offered when unlocked (urk agent)"}
          </Row>
          <Concealed key={`${id}:pk`} id={id} field="private_key" label="Private key" copying={copying} />
        </div>
      )}
      {custom.length > 0 && (
        <div className={s.fields}>
          {custom.map((c) =>
            c.kind === "concealed" ? (
              <Concealed key={`${id}:${c.id}`} id={id} field={`custom:${c.id}`} label={c.label} copying={copying} />
            ) : (
              <Row key={c.id} label={c.label} mark={`custom:${c.id}`} copying={copying} actions={<CopyButton label={c.label} getValue={() => Promise.resolve(c.value ?? "")} />}>
                {c.value}
              </Row>
            ),
          )}
        </div>
      )}
      {str(item.notes) !== "" && (
        <section className={s.notesCard} aria-label="Notes">
          <h2 className={s.fieldLabel}>Notes</h2>
          <div className={s.notes}>{str(item.notes)}</div>
        </section>
      )}
      {(item.tags ?? []).length > 0 && (
        <div className={s.tags}>
          <span className={s.fieldLabel} id="item-tags">
            Tags
          </span>
          <ul aria-labelledby="item-tags">
            {(item.tags ?? []).map((t) => (
              <li key={t} className={s.tag}>
                {t}
              </li>
            ))}
          </ul>
        </div>
      )}
      {history.length > 0 && (
        <details className={s.history}>
          <summary>Password history ({history.length})</summary>
          <div className={s.fields}>
            {history.map((h, i) => (
              <Concealed key={`${id}:h${String(i)}`} id={id} field={`history:${String(i)}`} label={new Date(h.replaced_at).toLocaleDateString()} copying={copying} />
            ))}
          </div>
        </details>
      )}
      <span className={s.meta}>Last edited {str(item["updated_at"]) === "" ? "—" : new Date(str(item["updated_at"])).toLocaleString(undefined, { dateStyle: "full", timeStyle: "short" })}</span>
      <ConfirmDialog
        open={confirmDelete}
        title="Delete this item?"
        description={`Your other devices delete it at their next sync. ${item.editable === true ? "You can undo this for a few seconds." : "You can't undo this."}`}
        confirm="Delete item"
        onConfirm={() => void doDelete()}
        onCancel={() => setConfirmDelete(false)}
      />
    </article>
  );
}
