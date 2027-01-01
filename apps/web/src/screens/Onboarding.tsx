/** Welcome, account creation with the Emergency Kit, sign-in and recovery (ux/screens.md §3.1–3.5). */
import { useEffect, useState } from "react";
import { errorText, useApp } from "../app/context";
import { CoreError } from "../core/client";
import type { StartMode } from "../landing/content";
import { BusyIcon, PrintIcon, SaveFileIcon } from "../ui/icons";
import { Actions, Banner, BrandMark, Button, ConfirmDialog, PasswordField, Steps, StrengthMeter, TextField, Wordmark, estimateStrength } from "../ui/kit";
import lockedArt from "../landing/img/locked.webp";
import removedArt from "../landing/img/device-removed.webp";
import s from "./screens.module.css";

/** Creating an account, in the order it happens (screens.md §3.2). */
const STEPS = ["Email", "Password", "Emergency Kit"];

function Shell({ children, wide }: { children: React.ReactNode; wide?: boolean }) {
  return (
    <main className={s.center}>
      <div className={`${s.card} ${wide === true ? s.wide : ""}`}>
        <div className={s.brand}>
          <BrandMark size={32} /> <Wordmark />
        </div>
        {children}
      </div>
    </main>
  );
}

function defaultDeviceName(): string {
  const ua = navigator.userAgent;
  const browser = /Firefox\//.test(ua) ? "Firefox" : /Edg\//.test(ua) ? "Edge" : /Chrome\//.test(ua) ? "Chrome" : /Safari\//.test(ua) ? "Safari" : "Browser";
  const os = /Mac OS X/.test(ua) ? "macOS" : /Windows/.test(ua) ? "Windows" : /iPhone|iPad/.test(ua) ? "iOS" : /Android/.test(ua) ? "Android" : /Linux/.test(ua) ? "Linux" : "this device";
  return `${browser} on ${os}`;
}

/** The forms before there is a vault here. `start` is what the user chose on the homepage. */
export function Welcome({ start }: { start: StartMode }) {
  const { home } = useApp();
  const [mode, setMode] = useState(start);
  const back = mode === start ? home : () => setMode(start);
  if (mode === "setup") return <Setup onBack={back} />;
  if (mode === "recover") return <Recover onBack={back} />;
  return <SignIn onBack={back} onOther={setMode} />;
}

/** ADR 0027 §4: an UrKey server has no sign-up, its administrator hands out setup codes. Only an open server (local development) needs none. */
function Setup({ onBack }: { onBack: () => void }) {
  const { call } = useApp();
  const [creation, setCreation] = useState<"setup_code" | "open" | null>(null);
  useEffect(() => {
    let live = true;
    call("serverInfo", undefined).then(
      (info) => live && setCreation(info.accountCreation),
      () => live && setCreation("setup_code"),
    );
    return () => {
      live = false;
    };
  }, [call]);
  if (creation === null)
    return (
      <Shell>
        <div className={s.progress} role="status">
          <BusyIcon size={16} className="spin" aria-hidden="true" /> Loading…
        </div>
      </Shell>
    );
  return <CreateAccount onBack={onBack} withSetupCode={creation === "setup_code"} />;
}

export function EmergencyKit({ email, secretKey, recoveryKey, server }: { email: string; secretKey?: string; recoveryKey?: string; server: string }) {
  return (
    <section className={s.kit} aria-label="Emergency Kit">
      <strong>UrKey Emergency Kit</strong>
      <div className={s.kitRow}>
        <span className={s.kitLabel}>Sign-in address</span>
        <span className={s.kitValue}>{server}</span>
      </div>
      <div className={s.kitRow}>
        <span className={s.kitLabel}>Email</span>
        <span className={s.kitValue}>{email}</span>
      </div>
      {secretKey !== undefined && (
        <div className={s.kitRow}>
          <span className={s.kitLabel}>Secret Key — needed to sign in on a new device</span>
          <span className={s.kitValue} data-testid="kit-secret-key">
            {secretKey}
          </span>
        </div>
      )}
      {recoveryKey !== undefined && (
        <div className={s.kitRow}>
          <span className={s.kitLabel}>Recovery Key — opens your vault if you forget your master password</span>
          <span className={s.kitValue} data-testid="kit-recovery-key">
            {recoveryKey}
          </span>
        </div>
      )}
      <div className={s.kitRow}>
        <span className={s.kitLabel}>Master password</span>
        <span className={s.kitValue}>______________________________</span>
      </div>
      <p className={s.kitNote}>
        Print this or store the file offline. Anyone with this kit can open your vault. Don&apos;t keep it in email or cloud notes. UrKey can&apos;t recover these
        for you.
      </p>
    </section>
  );
}

function download(name: string, text: string) {
  const url = URL.createObjectURL(new Blob([text], { type: "text/plain" }));
  const a = document.createElement("a");
  a.href = url;
  a.download = name;
  a.click();
  URL.revokeObjectURL(url);
}

/** Shows a kit and requires typing the last 4 characters of the Recovery Key (screens.md §3.2). */
export function KitStep({ email, secretKey, recoveryKey, onDone, doneLabel = "Continue" }: { email: string; secretKey?: string; recoveryKey?: string; onDone: () => void; doneLabel?: string }) {
  const { state } = useApp();
  const [confirm, setConfirm] = useState("");
  const tail = (recoveryKey ?? secretKey ?? "").replace(/-/g, "").slice(-4);
  const ok = confirm.trim().toUpperCase() === tail.toUpperCase();
  const text = [
    "UrKey Emergency Kit",
    `Sign-in address: ${state.apiOrigin}`,
    `Email: ${email}`,
    secretKey === undefined ? "" : `Secret Key: ${secretKey}`,
    recoveryKey === undefined ? "" : `Recovery Key: ${recoveryKey}`,
    "Master password: ____________",
    "Store offline. Anyone with this kit can open your vault.",
  ]
    .filter(Boolean)
    .join("\n");
  return (
    <div className={s.stack}>
      <EmergencyKit email={email} server={state.apiOrigin} {...(secretKey === undefined ? {} : { secretKey })} {...(recoveryKey === undefined ? {} : { recoveryKey })} />
      <Actions>
        <Button onClick={() => window.print()}>
          <PrintIcon size={16} aria-hidden="true" /> Print…
        </Button>
        <Button onClick={() => download("urkey-emergency-kit.txt", text)}>
          <SaveFileIcon size={16} aria-hidden="true" /> Save as a text file
        </Button>
      </Actions>
      <TextField
        label={`To continue, type the last 4 characters of your ${recoveryKey === undefined ? "Secret Key" : "Recovery Key"}`}
        value={confirm}
        onChange={(e) => setConfirm(e.target.value)}
        autoComplete="off"
        mono
      />
      <Button variant="primary" disabled={!ok} onClick={onDone}>
        {doneLabel}
      </Button>
    </div>
  );
}

function CreateAccount({ onBack, withSetupCode }: { onBack: () => void; withSetupCode: boolean }) {
  const { call, refreshItems } = useApp();
  const [step, setStep] = useState<"email" | "password" | "working" | "kit">("email");
  const [email, setEmail] = useState("");
  const [setupCode, setSetupCode] = useState("");
  const codeOk = setupCode.replace(/[\s-]/g, "").length === 26;
  const [password, setPassword] = useState("");
  const [repeat, setRepeat] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [kit, setKit] = useState<{ secretKeyText: string; recoveryKeyText: string } | null>(null);

  const submitPassword = async (e: { preventDefault(): void }) => {
    e.preventDefault();
    if (password !== repeat) {
      setError("The passwords don't match.");
      return;
    }
    if (password.length < 10) {
      setError("Use at least 10 characters.");
      return;
    }
    setError(null);
    setStep("working");
    window.dispatchEvent(new CustomEvent("urkey:kit-start"));
    try {
      setKit(await call("createAccount", { email, password, deviceName: defaultDeviceName(), ...(withSetupCode ? { setupCode } : {}) }));
      setSetupCode(""); // not kept after use
      setStep("kit");
    } catch (err) {
      window.dispatchEvent(new CustomEvent("urkey:kit-cancel"));
      setError(errorText(err));
      setStep(err instanceof CoreError && err.code === "registration_closed" ? "email" : "password");
    }
  };

  if (step === "kit" && kit !== null) {
    return (
      <Shell wide>
        <Steps labels={STEPS} current={2} />
        <h1 className={s.title}>Save your Emergency Kit</h1>
        <p className={s.lead}>This is the only time we can show your Recovery Key. Your Secret Key is also saved on this device.</p>
        <KitStep email={email} secretKey={kit.secretKeyText} recoveryKey={kit.recoveryKeyText} onDone={() => {
            void refreshItems();
            window.dispatchEvent(new CustomEvent("urkey:kit-done"));
          }} doneLabel="Open my vault" />
      </Shell>
    );
  }
  return (
    <Shell>
      <Steps labels={STEPS} current={step === "email" ? 0 : 1} />
      {step === "email" ? (
        <form
          className={s.stack}
          onSubmit={(e) => {
            e.preventDefault();
            setError(null);
            setStep("password");
          }}
        >
          <h1 className={s.title}>{withSetupCode ? "Set up your account" : "Create your vault"}</h1>
          {withSetupCode && <p className={s.lead}>Use the setup code your server&apos;s administrator gave you. If it was made for one email, use that email.</p>}
          <TextField
            label="Email"
            type="email"
            required
            value={email}
            onChange={(e) => setEmail(e.target.value)}
            hint={withSetupCode ? "You sign in with it on every device. No marketing." : "Used only to sign in. No marketing."}
            autoFocus
          />
          {withSetupCode && (
            <PasswordField
              label="Setup code"
              value={setupCode}
              onChange={(e) => setSetupCode(e.target.value)}
              autoComplete="off"
              hint="26 letters and digits, like ABCDE-FGHIJ-KLMNO-PQRST-UVWXY-Z."
            />
          )}
          {error !== null && <Banner tone="danger">{error}</Banner>}
          <Actions>
            <Button onClick={onBack}>Back</Button>
            <Button variant="primary" type="submit" disabled={withSetupCode && !codeOk}>
              Continue
            </Button>
          </Actions>
        </form>
      ) : (
        <form className={s.stack} onSubmit={(e) => void submitPassword(e)}>
          <h1 className={s.title}>Choose a master password</h1>
          <p className={s.lead}>We can&apos;t reset it for you. Your Recovery Key can, so keep your Emergency Kit safe.</p>
          <PasswordField label="Master password" value={password} onChange={(e) => setPassword(e.target.value)} autoFocus disabled={step === "working"} />
          <StrengthMeter password={password} />
          {password.length > 0 && estimateStrength(password).bits < 40 && <Banner tone="warn">This password is easy to guess. Consider a longer passphrase.</Banner>}
          <PasswordField label="Repeat master password" value={repeat} onChange={(e) => setRepeat(e.target.value)} disabled={step === "working"} error={error} />
          {step === "working" ? (
            <div className={s.progress} role="status">
              <BusyIcon size={16} className="spin" aria-hidden="true" /> Creating your keys…
            </div>
          ) : (
            <Actions>
              <Button
                onClick={() => {
                  setError(null);
                  setStep("email");
                }}
              >
                Back
              </Button>
              <Button variant="primary" type="submit">
                Create vault
              </Button>
            </Actions>
          )}
        </form>
      )}
    </Shell>
  );
}

function SignIn({ onBack, onOther }: { onBack: () => void; onOther: (mode: StartMode) => void }) {
  const { call } = useApp();
  const [email, setEmail] = useState("");
  const [secretKey, setSecretKey] = useState("");
  const [password, setPassword] = useState("");
  const [deviceName, setDeviceName] = useState(defaultDeviceName());
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const valid = /^\s*UK1/i.test(secretKey.replace(/[-\s]/g, "")) && secretKey.replace(/[-\s]/g, "").length === 30;
  const submit = async (e: { preventDefault(): void }) => {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await call("signIn", { email, secretKey, password, deviceName });
    } catch (err) {
      setError(errorText(err));
      setBusy(false);
    }
  };
  return (
    <Shell>
      <form className={s.stack} onSubmit={(e) => void submit(e)}>
        <h1 className={s.title}>Sign in on this device</h1>
        <TextField label="Email" type="email" required value={email} onChange={(e) => setEmail(e.target.value)} autoFocus />
        <PasswordField
          label="Secret Key"
          value={secretKey}
          onChange={(e) => setSecretKey(e.target.value)}
          hint={secretKey === "" ? "From your Emergency Kit, starts with UK1-" : valid ? "Looks right." : "Keep typing — the format is UK1-XXXXXX-XXXXX-XXXXX-XXXXX-XXXXXX."}
        />
        <PasswordField label="Master password" value={password} onChange={(e) => setPassword(e.target.value)} />
        <TextField label="Device name" value={deviceName} onChange={(e) => setDeviceName(e.target.value)} maxLength={64} hint="Shown in your device list." />
        {error !== null && <Banner tone="danger">{error}</Banner>}
        {busy ? (
          <div className={s.progress} role="status">
            <BusyIcon size={16} className="spin" aria-hidden="true" /> Signing in…
          </div>
        ) : (
          <>
            <Actions>
              <Button onClick={onBack}>Back</Button>
              <Button variant="primary" type="submit" disabled={!valid || password === ""}>
                Sign in
              </Button>
            </Actions>
            <button type="button" className={s.linkButton} onClick={() => onOther("setup")}>
              First time? Use a setup code
            </button>
            <button type="button" className={s.linkButton} onClick={() => onOther("recover")}>
              Use a Recovery Key
            </button>
          </>
        )}
      </form>
    </Shell>
  );
}

function Recover({ onBack }: { onBack: () => void }) {
  const { call } = useApp();
  const [step, setStep] = useState<"key" | "password" | "kit">("key");
  const [email, setEmail] = useState("");
  const [rk, setRk] = useState("");
  const [password, setPassword] = useState("");
  const [repeat, setRepeat] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [kit, setKit] = useState<{ secretKeyText: string; recoveryKeyText: string } | null>(null);

  const start = async (e: { preventDefault(): void }) => {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await call("recoveryStart", { email, recoveryKey: rk, deviceName: defaultDeviceName() });
      setStep("password");
    } catch (err) {
      setError(errorText(err));
    } finally {
      setBusy(false);
    }
  };
  const finish = async (e: { preventDefault(): void }) => {
    e.preventDefault();
    if (password !== repeat) {
      setError("The passwords don't match.");
      return;
    }
    if (password.length < 10) {
      setError("Use at least 10 characters.");
      return;
    }
    setBusy(true);
    setError(null);
    window.dispatchEvent(new CustomEvent("urkey:kit-start"));
    try {
      setKit(await call("recoveryFinish", { newPassword: password }));
      setStep("kit");
    } catch (err) {
      window.dispatchEvent(new CustomEvent("urkey:kit-cancel"));
      setError(errorText(err));
    } finally {
      setBusy(false);
    }
  };

  if (step === "kit" && kit !== null) {
    return (
      <Shell wide>
        <h1 className={s.title}>Your new Emergency Kit</h1>
        <p className={s.lead}>Your old Secret Key and Recovery Key no longer work. All your other devices were signed out.</p>
        <KitStep email={email} secretKey={kit.secretKeyText} recoveryKey={kit.recoveryKeyText} onDone={() => window.dispatchEvent(new CustomEvent("urkey:kit-done"))} doneLabel="Open my vault" />
      </Shell>
    );
  }
  return (
    <Shell>
      {step === "key" ? (
        <form className={s.stack} onSubmit={(e) => void start(e)}>
          <h1 className={s.title}>Recover your vault</h1>
          <Banner tone="warn">This signs out all your other devices and replaces your master password, Secret Key and Recovery Key.</Banner>
          <TextField label="Email" type="email" required value={email} onChange={(e) => setEmail(e.target.value)} autoFocus />
          <PasswordField label="Recovery Key" value={rk} onChange={(e) => setRk(e.target.value)} hint="From your Emergency Kit, starts with UKR1-" />
          {error !== null && <Banner tone="danger">{error}</Banner>}
          <Actions>
            <Button onClick={onBack}>Back</Button>
            <Button variant="primary" type="submit" disabled={busy || rk === ""}>
              {busy ? "Checking…" : "Continue"}
            </Button>
          </Actions>
        </form>
      ) : (
        <form className={s.stack} onSubmit={(e) => void finish(e)}>
          <h1 className={s.title}>Choose a new master password</h1>
          <PasswordField label="New master password" value={password} onChange={(e) => setPassword(e.target.value)} autoFocus />
          <StrengthMeter password={password} />
          <PasswordField label="Repeat new master password" value={repeat} onChange={(e) => setRepeat(e.target.value)} error={error} />
          <Button variant="primary" type="submit" disabled={busy}>
            {busy ? "Creating new keys…" : "Replace my keys"}
          </Button>
        </form>
      )}
    </Shell>
  );
}

/** What "Remove account from this device" destroys (docs/ux/ui-language.md §3). */
export const REMOVE_ACCOUNT_TEXT =
  "Everything UrKey saved in this browser is deleted, and changes that did not sync are lost. Your vault stays on the server and on your other devices.";

const LOCK_REASONS: Record<string, string> = {
  idle: "Locked after a period of inactivity.",
  keys_changed: "Your vault key was changed on another device. Unlock to continue — your unsynced changes are kept.",
  password_changed: "Your master password was changed on another device. Use the new one.",
};

export function LockScreen() {
  const { call, state, home } = useApp();
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [forgetting, setForgetting] = useState(false);
  const submit = async (e: { preventDefault(): void }) => {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await call("unlock", { password });
    } catch (err) {
      setError(errorText(err));
      setBusy(false);
    }
  };
  return (
    <Shell>
      <form className={s.stack} onSubmit={(e) => void submit(e)}>
        <img className={s.art} src={lockedArt} alt="" width={132} height={132} draggable={false} />
        <h1 className={s.title}>Your vault is locked</h1>
        <p className={s.lead}>{state.email}</p>
        {state.lockReason !== null && LOCK_REASONS[state.lockReason] !== undefined && <Banner tone="info">{LOCK_REASONS[state.lockReason]}</Banner>}
        <PasswordField label="Master password" value={password} onChange={(e) => setPassword(e.target.value)} autoFocus error={error} />
        <Button variant="primary" type="submit" disabled={busy || password === ""}>
          {busy ? "Unlocking…" : "Unlock"}
        </Button>
        <button type="button" className={s.linkButton} onClick={() => setForgetting(true)}>
          Forgot your password? Use your Recovery Key
        </button>
        <button type="button" className={s.linkButton} onClick={home}>
          Back to the homepage
        </button>
      </form>
      <ConfirmDialog
        open={forgetting}
        title="Remove this account from this device?"
        description={`${REMOVE_ACCOUNT_TEXT} Then choose "Use a Recovery Key" to set a new password.`}
        confirm="Remove and use Recovery Key"
        onConfirm={() => void call("forget", undefined)}
        onCancel={() => setForgetting(false)}
      />
    </Shell>
  );
}

export function Revoked() {
  const { call } = useApp();
  const [forgetting, setForgetting] = useState(false);
  return (
    <Shell>
      <img className={s.art} src={removedArt} alt="" width={132} height={132} draggable={false} />
      <h1 className={s.title}>This device was removed from your account</h1>
      <p className={s.lead}>It can no longer sync. Remove the encrypted data stored here, then sign in again if this was a mistake.</p>
      <Button variant="primary" onClick={() => setForgetting(true)}>
        Remove account from this device
      </Button>
      <ConfirmDialog
        open={forgetting}
        title="Remove this account from this device?"
        description="Everything UrKey saved in this browser is deleted, and changes that did not sync are lost."
        confirm="Remove account"
        onConfirm={() => void call("forget", undefined)}
        onCancel={() => setForgetting(false)}
      />
    </Shell>
  );
}
