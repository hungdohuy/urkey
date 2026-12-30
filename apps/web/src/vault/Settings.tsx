/** Settings (ux/screens.md §3.13; recovery.md §4; devices.md §4, §6). */
import { useCallback, useEffect, useId, useState } from "react";
import { errorText, useApp } from "../app/context";
import type { DeviceRecord, SecurityEvent } from "../core/protocol";
import { KitStep, REMOVE_ACCOUNT_TEXT } from "../screens/Onboarding";
import { installedRelease } from "../sw/register";
import { ActivityIcon, AppearanceIcon, BackupIcon, DevicesIcon, InfoIcon, OpensIcon, SecurityIcon } from "../ui/icons";
import { Actions, Banner, Button, ConfirmDialog, EmptyState, Modal, PasswordField, StrengthMeter, Tabs, TextField, css } from "../ui/kit";
import noEventsArt from "../landing/img/no-events.webp";
import s from "./vault.module.css";

const EVENT_TEXT: Record<string, string> = {
  device_enrolled: "New device added",
  device_revoked: "Device removed",
  password_changed: "Master password changed",
  secret_key_rotated: "Secret Key changed",
  recovery_used: "Recovery Key used",
  recovery_key_rotated: "Recovery Key replaced",
  vmk_rotated: "Vault key changed",
};

/** A row that opens a dialog. Its name is the action alone; the line under it is the description. */
function OpenRow({ title, hint, onClick }: { title: string; hint: string; onClick: () => void }) {
  const id = useId();
  return (
    <button type="button" className={s.settingRow} aria-labelledby={`${id}t`} aria-describedby={`${id}h`} onClick={onClick}>
      <span className={s.settingText}>
        <span id={`${id}t`} className={s.settingTitle}>
          {title}
        </span>
        <span id={`${id}h`} className={s.meta}>
          {hint}
        </span>
      </span>
      <OpensIcon size={16} aria-hidden="true" />
    </button>
  );
}

type Dialog = null | "password" | "secretKey" | "recoveryKey" | "vaultKey" | "showSecretKey";

function SecurityTab() {
  const { call, settings, saveSettings, toast, state } = useApp();
  const [dialog, setDialog] = useState<Dialog>(null);
  const [pw, setPw] = useState("");
  const [pw2, setPw2] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [kit, setKit] = useState<{ secret?: string; recovery?: string; unconfirmed?: boolean } | null>(null);
  const close = () => {
    setDialog(null);
    setPw("");
    setPw2("");
    setError(null);
    setKit(null);
    setBusy(false);
  };
  const run = async (fn: () => Promise<void>) => {
    setBusy(true);
    setError(null);
    try {
      await fn();
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(false);
    }
  };
  const submit = (e: { preventDefault(): void }) => {
    e.preventDefault();
    void run(async () => {
      if (dialog === "password") {
        if (pw !== pw2) throw new Error("mismatch");
        await call("changePassword", { newPassword: pw });
        toast("Master password changed. Use it on all your devices.", "ok");
        close();
      } else if (dialog === "secretKey") {
        const r = await call("rotateSecretKey", { password: pw });
        setKit({ secret: r.secretKeyText, unconfirmed: !r.confirmed });
      } else if (dialog === "recoveryKey") {
        const r = await call("replaceRecoveryKey", undefined);
        setKit({ recovery: r.recoveryKeyText, unconfirmed: !r.confirmed });
      } else if (dialog === "vaultKey") {
        const r = await call("rotateVaultKey", { password: pw });
        setKit({ recovery: r.recoveryKeyText, unconfirmed: !r.confirmed });
      } else if (dialog === "showSecretKey") {
        setKit({ secret: await call("secretKeyText", undefined) });
      }
    });
  };
  const DESC: Record<Exclude<Dialog, null>, string> = {
    password: "Your items are not re-encrypted. Other devices will ask for the new password after they sync.",
    secretKey: "You'll get a new Emergency Kit. Other devices will ask for the new Secret Key after they sync.",
    recoveryKey: "Your old Recovery Key stops working immediately. You'll get a new Emergency Kit.",
    vaultKey: "Every item is re-encrypted with a new key. Use this after removing a lost device. You'll also get a new Recovery Key.",
    showSecretKey: "Your Secret Key is stored on this device. You need it to sign in on a new one.",
  };
  const TITLE: Record<Exclude<Dialog, null>, string> = {
    password: "Change master password",
    secretKey: "Change Secret Key",
    recoveryKey: "Replace Recovery Key",
    vaultKey: "Change vault key",
    showSecretKey: "Your Secret Key",
  };
  const CONFIRM: Record<Exclude<Dialog, null>, string> = {
    password: "Change password",
    secretKey: "Change Secret Key",
    recoveryKey: "Replace Recovery Key",
    vaultKey: "Change vault key",
    showSecretKey: "Show Secret Key",
  };
  return (
    <>
      <h2 className={s.groupTitle}>Unlock</h2>
      <div className={s.rows}>
        <label className={s.settingRow}>
          <span className={`${s.settingText ?? ""} ${s.settingTitle ?? ""}`}>Lock automatically after</span>
          <select className={s.select} value={settings.autoLockMinutes} onChange={(e) => void saveSettings({ ...settings, autoLockMinutes: Number(e.target.value) })}>
            {[1, 5, 10, 30, 60].map((m) => (
              <option key={m} value={m}>
                {m === 60 ? "1 hour" : `${String(m)} minute${m === 1 ? "" : "s"}`}
              </option>
            ))}
          </select>
        </label>
      </div>
      <h2 className={s.groupTitle}>Keys</h2>
      <div className={s.rows}>
        <OpenRow title="Show Secret Key…" hint="You need it to sign in on a new device." onClick={() => setDialog("showSecretKey")} />
        <OpenRow title="Change master password…" hint="The new one opens your vault on every device." onClick={() => setDialog("password")} />
        <OpenRow title="Change Secret Key…" hint="Makes a new Emergency Kit." onClick={() => setDialog("secretKey")} />
        <OpenRow title="Replace Recovery Key…" hint="The old one stops working at once." onClick={() => setDialog("recoveryKey")} />
        <OpenRow title="Change vault key…" hint="Encrypts every item again. Use it after losing a device." onClick={() => setDialog("vaultKey")} />
      </div>
      <Modal open={dialog !== null} onOpenChange={(o) => !o && close()} title={dialog === null ? "" : TITLE[dialog]} description={dialog === null ? "" : DESC[dialog]}>
        {kit !== null ? (
          <>
          {kit.unconfirmed === true && (
            <Banner tone="warn">
              <span>
                We couldn&apos;t reach the server to confirm this change. Keep <strong>both</strong> your current and this new {kit.secret === undefined ? "Recovery Key" : "Secret Key"} until you can repeat the change online. One of them works.
              </span>
            </Banner>
          )}
          <KitStep email={state.email ?? ""} {...(kit.secret === undefined ? {} : { secretKey: kit.secret })} {...(kit.recovery === undefined ? {} : { recoveryKey: kit.recovery })} onDone={close} doneLabel="Done" />
          </>
        ) : (
          <form onSubmit={submit} style={{ display: "grid", gap: "var(--space-3)" }}>
            {dialog === "password" && (
              <>
                <PasswordField label="New master password" value={pw} onChange={(e) => setPw(e.target.value)} autoFocus />
                <StrengthMeter password={pw} />
                <PasswordField label="Repeat new master password" value={pw2} onChange={(e) => setPw2(e.target.value)} />
              </>
            )}
            {(dialog === "secretKey" || dialog === "vaultKey") && <PasswordField label="Master password" value={pw} onChange={(e) => setPw(e.target.value)} autoFocus />}
            {error !== null && <Banner tone="danger">{error === "Something went wrong. Try again." && pw !== pw2 ? "The passwords don't match." : error}</Banner>}
            <Actions>
              <Button onClick={close}>Cancel</Button>
              <Button variant="primary" type="submit" disabled={busy}>
                {busy ? "Working…" : dialog === null ? "" : CONFIRM[dialog]}
              </Button>
            </Actions>
          </form>
        )}
      </Modal>
    </>
  );
}

function DevicesTab() {
  const { call, toast } = useApp();
  const [devices, setDevices] = useState<DeviceRecord[]>([]);
  const [me, setMe] = useState("");
  const [target, setTarget] = useState<DeviceRecord | null>(null);
  const [rename, setRename] = useState<DeviceRecord | null>(null);
  const [name, setName] = useState("");
  const load = useCallback(() => {
    void call("account", undefined)
      .then((a) => {
        setDevices(a.devices);
        setMe(a.thisDevice);
      })
      .catch((e: unknown) => toast(errorText(e), "error"));
  }, [call, toast]);
  useEffect(load, [load]);
  const [now] = useState(() => Date.now());
  const inactive = (d: DeviceRecord) => now - d.last_seen_at > 180 * 86_400_000;
  return (
    <>
      <ul className={s.rows} style={{ listStyle: "none", margin: 0, padding: 0 }}>
        {devices.map((d) => (
          <li key={d.device_id} className={s.settingRow}>
            <span className={s.settingText}>
              <span className={s.settingTitle}>
                {d.name}
                {d.device_id === me && <span className={`${s.pill ?? ""} ${s.pillOk ?? ""}`}>This device</span>}
                {d.revoked_at !== null && <span className={s.pill}>Removed</span>}
                {d.revoked_at === null && inactive(d) && <span className={s.pill}>Inactive</span>}
              </span>
              <span className={s.meta}>
                {d.platform} · Last active {new Date(d.last_seen_at).toLocaleString()}
              </span>
              <span className={s.meta}>
                {d.enrolled_via === "login" ? "Signed in" : d.enrolled_via === "recovery" ? "Recovered" : "Created"} {new Date(d.created_at).toLocaleDateString()}
              </span>
            </span>
            {d.revoked_at === null && (
              <span className={s.settingActions}>
                <Button
                  variant="ghost"
                  onClick={() => {
                    setRename(d);
                    setName(d.name);
                  }}
                >
                  Rename…
                </Button>
                {d.device_id !== me && (
                  <Button variant="ghost" className={css.dangerText} onClick={() => setTarget(d)}>
                    Remove
                  </Button>
                )}
              </span>
            )}
          </li>
        ))}
      </ul>
      <ConfirmDialog
        open={target !== null}
        title={`Remove "${target?.name ?? ""}"?`}
        description="It is signed out and can no longer sync. Anything it already has stays on it. If it was lost, also change your vault key (Security tab)."
        confirm="Remove device"
        onCancel={() => setTarget(null)}
        onConfirm={() => {
          if (target === null) return;
          void call("revokeDevice", { deviceId: target.device_id })
            .then(() => {
              toast("Device removed. If it was lost, change your vault key.", "ok");
              setTarget(null);
              load();
            })
            .catch((e: unknown) => toast(errorText(e), "error"));
        }}
      />
      <Modal open={rename !== null} onOpenChange={(o) => !o && setRename(null)} title="Rename device">
        <TextField label="Name" value={name} maxLength={64} onChange={(e) => setName(e.target.value)} />
        <Actions>
          <Button onClick={() => setRename(null)}>Cancel</Button>
          <Button
            variant="primary"
            disabled={name.trim() === ""}
            onClick={() => {
              if (rename === null) return;
              void call("renameDevice", { deviceId: rename.device_id, name: name.trim() }).then(() => {
                setRename(null);
                load();
              });
            }}
          >
            Rename
          </Button>
        </Actions>
      </Modal>
    </>
  );
}

function ActivityTab() {
  const { call, sync, toast } = useApp();
  const [accepting, setAccepting] = useState(false);
  const [events, setEvents] = useState<SecurityEvent[]>([]);
  const load = useCallback(() => void call("events", undefined).then((e) => setEvents([...e].reverse())), [call]);
  useEffect(load, [load, sync?.unread_events]);
  return (
    <>
      {sync?.rollback === true && (
        <Banner tone="danger">
          <span>The server returned older data than this device has seen, so syncing is paused. This happens when the server was restored from an older backup.</span>
          <Button onClick={() => setAccepting(true)}>Accept the server&apos;s data</Button>
        </Banner>
      )}
      <ConfirmDialog
        open={accepting}
        title="Accept the server's data?"
        description="Do this only if you trust the server again. Newer items that only this device has are kept and sent back to it. Items you deleted since the server's backup can come back."
        confirm="Accept and resync"
        onCancel={() => setAccepting(false)}
        onConfirm={() => {
          setAccepting(false);
          void call("resyncFromServer", undefined).catch((e: unknown) => toast(errorText(e), "error"));
        }}
      />
      {events.length === 0 ? (
        <div className={s.section}>
          <EmptyState title="No security events yet" art={noEventsArt} />
        </div>
      ) : (
        <ul className={s.rows} style={{ listStyle: "none", margin: 0, padding: 0 }}>
          {events.map((e) => (
            <li key={e.seq} className={s.settingRow}>
              <span className={s.settingText}>
                <span style={{ fontWeight: e.acknowledged ? 400 : 600 }}>{EVENT_TEXT[e.event.kind] ?? e.event.kind}</span>
                <span className={s.meta}>{new Date(e.event.created_at).toLocaleString()}</span>
              </span>
              {!e.acknowledged && (
                <Button variant="ghost" onClick={() => void call("ackEvent", { seq: e.seq }).then(load)}>
                  Dismiss
                </Button>
              )}
            </li>
          ))}
        </ul>
      )}
      <p className={s.meta} style={{ margin: 0 }}>
        Don&apos;t recognise a new device? Remove it under Devices, then change your master password and vault key.
      </p>
    </>
  );
}

function AppearanceTab() {
  const { settings, saveSettings } = useApp();
  return (
    <div className={s.rows}>
      <label className={s.settingRow}>
        <span className={`${s.settingText ?? ""} ${s.settingTitle ?? ""}`}>Theme</span>
        <select className={s.select} value={settings.theme} onChange={(e) => void saveSettings({ ...settings, theme: e.target.value as "system" | "light" | "dark" })}>
          <option value="system">System</option>
          <option value="light">Light</option>
          <option value="dark">Dark</option>
        </select>
      </label>
    </div>
  );
}

/** Encrypted export and restore (ADR 0017, roadmap P7). */
function BackupTab() {
  const { call, toast } = useApp();
  const [file, setFile] = useState<File | null>(null);
  const [pw, setPw] = useState("");
  const [secret, setSecret] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const download = async () => {
    try {
      const json = await call("exportVault", undefined);
      const url = URL.createObjectURL(new Blob([json], { type: "application/json" }));
      const a = document.createElement("a");
      a.href = url;
      a.download = `urkey-export-${new Date().toISOString().slice(0, 10)}.json`;
      a.click();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
      toast("Encrypted export saved. It opens with your current master password and Secret Key.", "ok");
    } catch (e) {
      toast(errorText(e), "error");
    }
  };
  const restore = (e: { preventDefault(): void }) => {
    e.preventDefault();
    if (file === null) return;
    setBusy(true);
    setError(null);
    void (async () => {
      try {
        const added = await call("restoreExport", { json: await file.text(), password: pw, secretKey: secret });
        toast(`Restored ${String(added)} item${added === 1 ? "" : "s"} as new items.`, "ok");
        setPw("");
        setSecret("");
        setFile(null);
      } catch (err) {
        const text = errorText(err);
        setError(text.startsWith("Couldn't unlock") ? "Couldn't open the export. Check the master password and Secret Key it was made with." : text);
      } finally {
        setBusy(false);
      }
    })();
  };
  return (
    <>
      <h2 className={s.groupTitle}>Export</h2>
      <div className={s.section}>
      <p style={{ margin: 0 }}>
        An export is an encrypted copy of your items. It opens only with the master password and Secret Key you have when you make it, so keep it with your Emergency Kit.
      </p>
      <div>
        <Button onClick={() => void download()}>Export an encrypted copy</Button>
      </div>
      </div>
      <h2 className={s.groupTitle}>After a server restore</h2>
      <div className={s.section}>
        <p className={s.meta} style={{ margin: 0 }}>
          If the server was restored from an older backup, this device can miss changes. Resyncing pulls everything from the server again and sends back anything newer that only this device has.
        </p>
        <div>
          <Button
            onClick={() => {
              void call("resyncFromServer", undefined)
                .then(() => toast("Resynced with the server.", "ok"))
                .catch((e: unknown) => toast(errorText(e), "error"));
            }}
          >
            Resync from the server
          </Button>
        </div>
      </div>
      <h2 className={s.groupTitle}>Restore from an export</h2>
      <form className={s.section} onSubmit={restore} aria-label="Restore from an export">
        <p className={s.meta} style={{ margin: 0 }}>
          Items from the export are added to this vault as new items. Nothing is replaced.
        </p>
        <label className={css.field}>
          <span className={css.label}>Export file</span>
          <input className={css.input} type="file" accept=".json,application/json" onChange={(e) => setFile(e.target.files?.[0] ?? null)} />
        </label>
        <PasswordField label="Master password of the export" value={pw} onChange={(e) => setPw(e.target.value)} />
        <TextField label="Secret Key of the export" value={secret} onChange={(e) => setSecret(e.target.value)} autoComplete="off" spellCheck={false} />
        {error !== null && <Banner tone="danger">{error}</Banner>}
        <Actions>
          <Button variant="primary" type="submit" disabled={busy || file === null || pw === "" || secret === ""}>
            {busy ? "Restoring…" : "Restore"}
          </Button>
        </Actions>
      </form>
    </>
  );
}

function AboutTab() {
  const { state, call } = useApp();
  const [forget, setForget] = useState(false);
  const [release, setRelease] = useState("…");
  useEffect(() => {
    void installedRelease().then(setRelease);
  }, []);
  return (
    <div className={s.section}>
      <p style={{ margin: 0 }}>UrKey web {__APP_VERSION__}</p>
      <p className={s.meta} style={{ margin: 0 }}>
        Release hash: <span className={css.mono} data-testid="release-hash">{release}</span> — compare it with the published hash of this release.
      </p>
      <p className={s.meta} style={{ margin: 0 }}>
        Server: {state.apiOrigin}
      </p>
      <p className={s.meta} style={{ margin: 0 }}>
        EFF Large Wordlist © Electronic Frontier Foundation, CC BY 3.0 US.
        <br />
        Icons by Lucide, ISC License (<a href="/lucide-license.txt">license text</a>).
      </p>
      <div>
        <Button className={css.dangerText} onClick={() => setForget(true)}>
          Remove account from this device
        </Button>
      </div>
      <ConfirmDialog
        open={forget}
        title="Remove this account from this device?"
        description={REMOVE_ACCOUNT_TEXT}
        confirm="Remove account"
        onConfirm={() => void call("forget", undefined)}
        onCancel={() => setForget(false)}
      />
    </div>
  );
}

const TABS = [
  { id: "security", label: "Security", icon: <SecurityIcon size={16} aria-hidden="true" /> },
  { id: "devices", label: "Devices", icon: <DevicesIcon size={16} aria-hidden="true" /> },
  { id: "activity", label: "Activity", icon: <ActivityIcon size={16} aria-hidden="true" /> },
  { id: "backup", label: "Backup", icon: <BackupIcon size={16} aria-hidden="true" /> },
  { id: "appearance", label: "Appearance", icon: <AppearanceIcon size={16} aria-hidden="true" /> },
  { id: "about", label: "About", icon: <InfoIcon size={16} aria-hidden="true" /> },
];

export function SettingsPage({ tab, onTab }: { tab: string; onTab: (t: string) => void }) {
  return (
    <div className={s.editor}>
      <h1 className={s.detailTitle}>Settings</h1>
      <Tabs label="Settings" items={TABS} value={tab} onChange={onTab} />
      {tab === "security" && <SecurityTab />}
      {tab === "devices" && <DevicesTab />}
      {tab === "activity" && <ActivityTab />}
      {tab === "backup" && <BackupTab />}
      {tab === "appearance" && <AppearanceTab />}
      {tab === "about" && <AboutTab />}
    </div>
  );
}
