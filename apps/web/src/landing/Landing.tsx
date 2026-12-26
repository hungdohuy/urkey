/**
 * Landing page with the sign-in panel (ux/screens.md §3.1). Shown while this browser holds no account.
 * Plain React and CSS from our own origin: no third-party request, no tracking (R-SEC-11, CSP).
 * Every claim here must be true of the shipped code; numbers come from the crypto design.
 */
import {
  ArrowRight, AtSign, Check, ChevronDown, Clock, Cloud, CloudCog, CloudOff, Code, Container, Download, Eye, EyeOff, Fingerprint, Globe, HardDrive, Hash, KeyRound, Laptop, LockKeyhole, Menu, PanelTop, Pause, Play, QrCode, RefreshCw, Search, Server, ShieldCheck, Smartphone, SquareTerminal, Star, Tag, TextCursorInput, Timer, Waypoints, X, type LucideIcon,
} from "lucide-react";
import { useEffect, useState } from "react";
import { BrandMark, Button, Wordmark } from "../ui/kit";
import { installedRelease } from "../sw/register";
import download from "./download.json";
import { Guides } from "./guides";
import conflictArt from "./img/conflict.webp";
import createArt from "./img/create.webp";
import removedArt from "./img/device-removed.webp";
import kitArt from "./img/kit.webp";
import lockedArt from "./img/locked.webp";
import eventsArt from "./img/no-events.webp";
import waitArt from "./img/wait.webp";
import welcomeArt from "./img/welcome.webp";
import s from "./landing.module.css";
import { BitKey, ClipboardArt, CodesScene, GeneratorScene, Harvest, HomeMap, type HomeKind, Hub, Journey, KeyRecipe, MemoryArt, NoExchange, NoTrackersArt, SshScene, VaultScene } from "./scenes";

export type StartMode = "create" | "setup" | "signin" | "recover";
type Props = { creation: "setup_code" | "open" | null; onStart: (mode: StartMode) => void };

const NAV = [
  ["Features", "#features"],
  ["Codes", "#codes"],
  ["Security", "#security"],
  ["Apps", "#apps"],
  ["Hosting", "#hosting"],
  ["SSH", "#ssh"],
  ["Recovery", "#recovery"],
  ["Get started", "#start"],
] as const;

/** The only links that leave this origin. Plain links: nothing is loaded from GitHub (R-SEC-11). */
const REPO = "https://github.com/hungdohuy/urkey";
/** The published Mac download (docs/operations/release.md). A test keeps its version equal to this app's. */
const RELEASE = `${REPO}/releases/tag/v${download.version}`;
const DMG = `${REPO}/releases/download/v${download.version}/${download.file}`;

const PHRASES = ["your passwords", "your one-time codes", "your SSH keys", "your notes", "your vault"] as const;
const PHRASE_MS = 1150;

/** Runs through the phrases once and stops: motion ends within 5 s (WCAG 2.2.2) and never starts with reduced motion. */
function Phrase() {
  const [i, setI] = useState(() => (typeof window.matchMedia === "function" && !window.matchMedia("(prefers-reduced-motion: reduce)").matches ? 0 : PHRASES.length - 1));
  useEffect(() => {
    if (i >= PHRASES.length - 1) return;
    const timer = setTimeout(() => setI(i + 1), PHRASE_MS);
    return () => clearTimeout(timer);
  }, [i]);
  const last = i === PHRASES.length - 1;
  return (
    <>
      <span className={s.srOnly}>{PHRASES[PHRASES.length - 1]}.</span>
      <span className={s.phrase} aria-hidden="true">
        <span key={i} className={s.phraseText}>
          {PHRASES[i]}.
        </span>
        <svg className={`${s.underline} ${last ? s.underlineOn : ""}`} viewBox="0 0 400 12" preserveAspectRatio="none">
          <path d="M3 8C90 2 260 2 397 6" pathLength="1" />
        </svg>
      </span>
    </>
  );
}

function Ribbons() {
  return (
    <svg className={s.ribbons} viewBox="0 0 1440 800" preserveAspectRatio="xMaxYMid slice" aria-hidden="true">
      <defs>
        <linearGradient id="urkey-ribbon" x1="0" x2="1">
          <stop offset="0" className={s.stopClear} />
          <stop offset="0.45" className={s.stop3} />
          <stop offset="0.75" className={s.stop2} />
          <stop offset="1" className={s.stop1} />
        </linearGradient>
      </defs>
      <g fill="none" stroke="url(#urkey-ribbon)" strokeLinecap="round">
        <path d="M-40 760C260 560 420 840 700 660S1010 330 1480 420" strokeWidth="26" opacity="0.5" />
        <path d="M-40 700C240 620 460 720 720 600S1080 400 1480 300" strokeWidth="5" />
        <path d="M120 820C380 640 560 800 800 690S1120 520 1480 560" strokeWidth="10" opacity="0.7" />
        <path d="M420 60C640 180 760 20 940 130S1220 260 1480 130" strokeWidth="4" opacity="0.8" />
        <path d="M560 -20C700 120 900 40 1060 150S1300 190 1480 60" strokeWidth="16" opacity="0.35" />
      </g>
      <g className={s.sparks}>
        <path d="M-40 700C240 620 460 720 720 600S1080 400 1480 300" pathLength="100" />
        <path d="M420 60C640 180 760 20 940 130S1220 260 1480 130" pathLength="100" />
        <path d="M120 820C380 640 560 800 800 690S1120 520 1480 560" pathLength="100" />
      </g>
    </svg>
  );
}

function Header({ onStart }: Pick<Props, "onStart">) {
  const [open, setOpen] = useState(false);
  useEffect(() => {
    if (!open) return;
    const close = (e: KeyboardEvent) => e.key === "Escape" && setOpen(false);
    window.addEventListener("keydown", close);
    return () => window.removeEventListener("keydown", close);
  }, [open]);
  return (
    <header className={s.header}>
      <a className={s.brand} href="#top" aria-label="UrKey, top of the page">
        <BrandMark size={36} /> <Wordmark />
      </a>
      <nav className={`${s.nav} ${open ? s.navOpen : ""}`} id="landing-nav" aria-label="Main">
        {NAV.map(([label, href]) => (
          <a key={href} href={href} onClick={() => setOpen(false)}>
            {label}
          </a>
        ))}
      </nav>
      <div className={s.headerActions}>
        <a className={s.github} href={REPO} rel="noopener noreferrer">
          <Code size={18} aria-hidden="true" /> <span>GitHub</span>
        </a>
        <button type="button" className={s.signIn} onClick={() => onStart("signin")}>
          Sign in
        </button>
        <button type="button" className={s.menuToggle} aria-label={open ? "Close menu" : "Open menu"} aria-expanded={open} aria-controls="landing-nav" onClick={() => setOpen(!open)}>
          {open ? <X size={20} aria-hidden="true" /> : <Menu size={20} aria-hidden="true" />}
        </button>
      </div>
    </header>
  );
}

/** The sign-in panel. An UrKey server has no sign-up (ADR 0027 §4): only an open (local) server offers a new vault. */
function StartPanel({ creation, onStart }: Props) {
  return (
    <section className={s.panel} aria-labelledby="panel-title">
      <img className={s.panelArt} src={welcomeArt} width={512} height={512} alt="" />
      <h2 id="panel-title" className={s.panelTitle}>
        Open your vault
      </h2>
      <div className={s.choices}>
        {creation === "open" && (
          <Button variant="primary" onClick={() => onStart("create")}>
            Create a new vault
          </Button>
        )}
        <Button variant={creation === "open" ? "default" : "primary"} onClick={() => onStart("signin")}>
          Sign in on this device
        </Button>
        {creation === "setup_code" && <Button onClick={() => onStart("setup")}>First time on this server? Use a setup code</Button>}
        <Button variant="ghost" onClick={() => onStart("recover")}>
          Use a Recovery Key
        </Button>
      </div>
      <p className={s.panelNote}>UrKey is an alpha, and its independent security review is still to come. Use test data only for now.</p>
    </section>
  );
}

/** Short facts as icon and word, instead of sentences. */
function Chips({ items }: { items: readonly (readonly [LucideIcon, string])[] }) {
  return (
    <ul className={s.chips}>
      {items.map(([Icon, label]) => (
        <li key={label}>
          <Icon size={18} aria-hidden="true" /> {label}
        </li>
      ))}
    </ul>
  );
}

const FIND = [[Search, "Search"], [Tag, "Tags"], [Star, "Favorites"], [ShieldCheck, "Strength checked on your device"]] as const;
const CODE_FACTS = [[CloudOff, "Works offline"], [QrCode, "Camera or QR image"], [TextCursorInput, "iPhone AutoFill"], [RefreshCw, "On every device"]] as const;
const PLACES = [[TextCursorInput, "iPhone AutoFill"], [PanelTop, "Mac menu bar"], [Fingerprint, "Touch ID, Face ID"], [Waypoints, "SSH agent"], [CloudOff, "Works offline"]] as const;
const SSH_FACTS = [[SquareTerminal, "ssh, git push, signed commits"], [Check, "Approve apps you trust"], [Fingerprint, "Touch ID for chosen keys"]] as const;

/**
 * Where a vault can live. This must match the code: "This device" is in the Mac app only (ADR 0027 §7),
 * and the synced folder (§3) is not built.
 */
const HOMES = [
  { kind: "hosted", Icon: Cloud, name: "Hosted by UrKey", status: "By invitation", text: "We run the server.", rows: [["You need", "An invitation with a setup code"], ["Works with", "Web, Mac, iPhone, terminal"]] },
  { kind: "cloudflare", Icon: CloudCog, name: "Your Cloudflare account", status: "Available", text: "You run it, with the included script.", rows: [["You need", "A Cloudflare account and a domain"], ["Works with", "Web, Mac, iPhone, terminal"]] },
  { kind: "docker", Icon: Container, name: "Docker", status: "Available", text: "You run it, on your own machine.", rows: [["You need", "Docker, and HTTPS to reach it from other devices"], ["Works with", "Web, Mac, iPhone, terminal"]] },
  {
    kind: "device", Icon: HardDrive, name: "This device", status: "Available",
    text: "No server and no account. Your Mac has the only copy, so save encrypted copies elsewhere. Sync through iCloud Drive or Dropbox is planned.",
    rows: [["You need", "The Mac app, a free download"], ["Works with", "Mac"]],
  },
] as const;

/** What a server holds and what it never gets (threat model §7). Keep both lists complete and true. */
const KNOWS = [
  [EyeOff, "The server never gets", [[KeyRound, "Master password, Secret Key, Recovery Key"], [Globe, "Titles, websites, usernames"], [LockKeyhole, "Passwords and notes"], [Timer, "Secrets of one-time codes"], [SquareTerminal, "SSH private keys"], [Tag, "Tags, favorites, searches"]]],
  [Eye, "The server can see", [[AtSign, "Your email address"], [Laptop, "Device name, type, app version"], [Hash, "Number of items, rough size"], [Clock, "When you sync"], [RefreshCw, "When you change keys or devices"], [Waypoints, "Your IP address"]]],
] as const;

/** Vault encryption only. Sign-in is not post-quantum (ADR 0029, proposed), and the page says so. */
const QUANTUM = [
  [<BitKey key="a" count={256} />, "256-bit keys", "Every item has its own random key."],
  [<NoExchange key="b" />, "No key exchange to break", "No public-key encryption protects your vault, so there is none to crack."],
  [<BitKey key="c" count={128} />, "More than a password", "A random 128-bit Secret Key is mixed in on your device."],
] as const;

const FACTS = [
  [<BitKey key="a" count={128} />, "128-bit", "Secret Key, needed on every new device"],
  [<MemoryArt key="b" />, "64 MiB", "of memory for each guess at your master password"],
  [<ClipboardArt key="c" />, "30 seconds", "until the Mac app clears a password you copied"],
  [<NoTrackersArt key="d" />, "Zero", "trackers, ads and third-party scripts"],
] as const;

const SAFETY = [
  [kitArt, "Forgot your password?", "Your printed Emergency Kit has a Recovery Key."],
  [removedArt, "Lost a device?", "Remove it, then change the vault key."],
  [conflictArt, "Two edits of one item?", "Compare them. Keep either, or both."],
  [eventsArt, "Something new?", "The activity list shows new devices and key changes."],
  [waitArt, "Walked away?", "Auto-lock after one minute to an hour."],
] as const;

/** The release hash of the code running in this browser; "" until the service worker answers. */
function useRelease(): string {
  const [release, setRelease] = useState("");
  useEffect(() => {
    let on = true;
    const read = () => void installedRelease().then((r) => on && setRelease(r));
    read();
    if (!("serviceWorker" in navigator)) return () => void (on = false);
    navigator.serviceWorker.addEventListener("controllerchange", read); // the first visit installs it
    return () => {
      on = false;
      navigator.serviceWorker.removeEventListener("controllerchange", read);
    };
  }, []);
  return release;
}

function Source() {
  const release = useRelease();
  return (
    <section className={`${s.section} ${s.wash}`} id="source" aria-labelledby="source-title">
      <div className={`${s.container} ${s.split}`}>
        <div>
          <h2 id="source-title">Read the code, check the release</h2>
          <p>UrKey is open source under the MIT license: the apps, the server, the encryption and the threat model.</p>
          <div className={s.sourceLinks}>
            <a className={s.repoButton} href={DMG} rel="noopener noreferrer">
              <Download size={18} aria-hidden="true" /> Download for Mac
            </a>
            <a className={s.repoLink} href={REPO} rel="noopener noreferrer">
              View on GitHub
            </a>
            <a className={s.repoLink} href={RELEASE} rel="noopener noreferrer">
              Release notes
            </a>
            <a className={s.repoLink} href={`${REPO}/blob/main/LICENSE`} rel="noopener noreferrer">
              License
            </a>
          </div>
        </div>
        <div className={s.release}>
          <h3>
            <Tag size={20} aria-hidden="true" /> This release
          </h3>
          <dl>
            <div>
              <dt>Version</dt>
              <dd>{download.version}, alpha</dd>
            </div>
            <div>
              <dt>Mac app</dt>
              <dd>
                {download.file}, {download.megabytes} MB, for macOS 26 or newer. Not notarized by Apple yet, so macOS asks you to allow it. The iPhone and terminal
                apps are built from source.
              </dd>
            </div>
            <div>
              <dt>SHA-256 of the Mac download</dt>
              <dd>
                <code>{download.sha256}</code>
              </dd>
            </div>
            <div>
              <dt>Release hash of this web app</dt>
              <dd>
                <code data-testid="web-release-hash">{release === "" ? "Reading…" : release}</code>
              </dd>
            </div>
          </dl>
          <p className={s.small}>Settings › About shows the same hash. Once your vault is in this browser, a new release waits until you approve it.</p>
        </div>
      </div>
    </section>
  );
}

/** Everything that is built today, by area. Add a line only when the feature ships. */
const ALL = [
  [LockKeyhole, "Vault", ["Logins, secure notes and SSH keys", "Your own fields, and several websites per login", "Tags, favorites, search and sorting", "Encrypted export and restore"]],
  [KeyRound, "Passwords and codes", ["Random passwords, 8 to 64 characters", "Passphrases, 4 to 10 words", "One-time codes with a countdown", "Hidden until you ask, then hidden again"]],
  [RefreshCw, "Sync and devices", ["Edit offline, sync later", "Both versions kept when edits clash", "See and remove your devices", "Notices about new devices and changed keys"]],
  [ShieldCheck, "Security", ["Zero-knowledge server", "Post-quantum safe vault encryption", "Master password plus Secret Key", "Auto-lock and lock now", "Change your password, Secret Key, Recovery Key or vault key", "With a vault in it, the web app asks before it updates"]],
  [Laptop, "Mac", ["Unlock with Touch ID", "Search and copy from the menu bar", "SSH agent that asks, with apps you approve", "Copied passwords clear after 30 seconds"]],
  [Smartphone, "iPhone", ["Unlock with Face ID or Touch ID", "AutoFill for passwords and codes", "Scan QR codes with the camera", "Copy countdown on the Lock Screen"]],
  [SquareTerminal, "Terminal", ["Find and copy items with urk", "Passwords, codes and public keys", "SSH agent for ssh and git", "Export and restore"]],
  [Server, "Your server", ["Cloudflare or Docker Compose", "No public sign-up, only setup codes", "Stores data it cannot read", "No trackers and no ads"]],
] as const;

const STEPS = [
  [createArt, "Get a setup code", "The person who runs your server sends you a code."],
  [lockedArt, "Choose a master password", "It never leaves your device, so nobody can reset it for you."],
  [kitArt, "Save your Emergency Kit", "Print it or store it offline. It opens your vault on a new device."],
] as const;

/** Moving pictures run for longer than 5 s, so one button stops them all (WCAG 2.2.2). Hidden with reduced motion: nothing moves then. */
function MotionToggle({ paused, onToggle }: { paused: boolean; onToggle: () => void }) {
  return (
    <button type="button" className={s.motion} aria-label={paused ? "Play animations" : "Pause animations"} title={paused ? "Play animations" : "Pause animations"} onClick={onToggle}>
      {paused ? <Play size={18} aria-hidden="true" /> : <Pause size={18} aria-hidden="true" />}
    </button>
  );
}

export function Landing({ creation, onStart }: Props) {
  const first: StartMode = creation === "open" ? "create" : "setup";
  const [paused, setPaused] = useState(false);
  const [guide, setGuide] = useState<HomeKind>("hosted");
  return (
    <div className={s.page} id="top" data-paused={paused || undefined}>
      <Header onStart={onStart} />
      <main>
        <div className={s.hero}>
          <Ribbons />
          <div className={`${s.container} ${s.heroGrid}`}>
            <div>
              <h1 className={s.h1}>
                Only you can open <Phrase />
              </h1>
              <p className={s.heroLead}>UrKey is a <strong>zero-knowledge</strong> password manager. Your vault is encrypted on this device with <strong>post-quantum safe</strong> encryption.</p>
              <div className={s.heroLinks}>
                <a className={s.pill} href="#all">
                  See every feature <ArrowRight size={16} aria-hidden="true" />
                </a>
                <a className={s.quietLink} href="#security">
                  How it stays private
                </a>
              </div>
            </div>
            <StartPanel creation={creation} onStart={onStart} />
          </div>
        </div>

        <section className={`${s.section} ${s.wash}`} id="security" aria-labelledby="security-title">
          <div className={s.container}>
            <div className={s.center}>
              <h2 id="security-title">Zero knowledge: the server can&apos;t open your vault</h2>
              <p>Only your devices hold the keys. Whoever runs the server, or steals its data, gets unreadable bytes.</p>
            </div>
            <Journey />
            <div className={s.knows}>
              {KNOWS.map(([Icon, title, lines]) => (
                <div key={title}>
                  <h3>
                    <Icon size={22} aria-hidden="true" /> {title}
                  </h3>
                  <ul>
                    {lines.map(([LineIcon, l]) => (
                      <li key={l}>
                        <LineIcon size={22} aria-hidden="true" /> {l}
                      </li>
                    ))}
                  </ul>
                </div>
              ))}
            </div>
            <p className={s.small}>In a browser, the app itself comes from a server, so you also trust whoever runs that one. The Mac, iPhone and terminal apps don&apos;t load their code that way.</p>
          </div>
        </section>

        <section className={`${s.section} ${s.night}`} id="quantum" aria-labelledby="quantum-title">
          <div className={s.container}>
            <div className={s.center}>
              <h2 id="quantum-title">Harvest now, decrypt later? Not your vault</h2>
            </div>
            <Harvest />
            <ul className={s.quantum}>
              {QUANTUM.map(([art, title, text]) => (
                <li key={title}>
                  {art}
                  <h3>{title}</h3>
                  <p>{text}</p>
                </li>
              ))}
            </ul>
            <p className={s.notYet}>
              <strong>Not post-quantum yet: signing in.</strong> A future quantum computer could imitate you to the server, but that wouldn&apos;t decrypt your vault. A post-quantum sign-in is designed and not built yet. SSH keys depend on the servers you connect to.
            </p>
          </div>
        </section>

        <section className={s.section} id="features" aria-labelledby="features-title">
          <div className={`${s.container} ${s.split} ${s.artFirst} ${s.wideArt}`}>
            <VaultScene />
            <div>
              <h2 id="features-title">Logins, notes and SSH keys in one place</h2>
              <p>Find it, copy it, done. Strong passwords are built in.</p>
              <GeneratorScene />
              <Chips items={FIND} />
            </div>
          </div>
        </section>

        <section className={`${s.section} ${s.wash}`} id="codes" aria-labelledby="codes-title">
          <div className={`${s.container} ${s.split}`}>
            <div>
              <h2 id="codes-title">Your one-time codes, without a second app</h2>
              <p>Scan once. The code then sits beside its password.</p>
              <Chips items={CODE_FACTS} />
              <p className={s.small}>This puts codes and passwords behind one lock. For your most important accounts, a separate device or a security key is safer.</p>
            </div>
            <CodesScene />
          </div>
        </section>

        <section className={`${s.section} ${s.blue}`} id="apps" aria-labelledby="apps-title">
          <div className={`${s.container} ${s.split}`}>
            <div>
              <h2 id="apps-title">Use it where you work</h2>
              <p>One vault, in sync everywhere. The Mac and iPhone apps are still in private testing.</p>
              <Chips items={PLACES} />
            </div>
            <Hub />
          </div>
        </section>

        <section className={s.section} id="hosting" aria-labelledby="hosting-title">
          <div className={s.container}>
            <div className={s.center}>
              <h2 id="hosting-title">Choose where your vault lives</h2>
              <p>The encryption is the same everywhere.</p>
            </div>
            <ul className={s.homes}>
              {HOMES.map(({ kind, Icon, name, status, text, rows }) => (
                <li key={name}>
                  <HomeMap kind={kind} />
                  <span className={s.status}>{status}</span>
                  <h3>
                    <Icon size={20} aria-hidden="true" />
                    {name}
                  </h3>
                  <p>{text}</p>
                  <dl>
                    {rows.map(([k, v]) => (
                      <div key={k}>
                        <dt>{k}</dt>
                        <dd>{v}</dd>
                      </div>
                    ))}
                  </dl>
                  <a className={s.homeSteps} href="#guides" onClick={() => setGuide(kind)}>
                    See the steps <span className={s.srOnly}>for {name}</span> <ArrowRight size={16} aria-hidden="true" />
                  </a>
                </li>
              ))}
            </ul>
            <p className={s.small}>With a server, every device also keeps an encrypted copy that opens offline. To move, export and restore.</p>
            <Guides repo={REPO} dmg={DMG} kind={guide} onKind={setGuide} />
          </div>
        </section>

        <section className={`${s.section} ${s.wash}`} id="ssh" aria-labelledby="ssh-title">
          <div className={`${s.container} ${s.split} ${s.artFirst}`}>
            <SshScene />
            <div>
              <h2 id="ssh-title">An SSH agent that asks first</h2>
              <p>On the Mac, you see which app wants which key before UrKey signs.</p>
              <Chips items={SSH_FACTS} />
            </div>
          </div>
        </section>

        <section className={s.section} aria-labelledby="facts-title">
          <div className={s.container}>
            <div className={s.center}>
              <h2 id="facts-title">Hard to guess, quiet by design</h2>
              <p>Two secrets make the key, with published algorithms.</p>
            </div>
            <KeyRecipe />
            <dl className={s.facts}>
              {FACTS.map(([art, value, text]) => (
                <div key={value}>
                  <dt>
                    {art}
                    {value}
                  </dt>
                  <dd>{text}</dd>
                </div>
              ))}
            </dl>
          </div>
        </section>

        <section className={`${s.section} ${s.wash}`} id="recovery" aria-labelledby="recovery-title">
          <div className={s.container}>
            <div className={s.center}>
              <h2 id="recovery-title">Ready for a lost phone or a forgotten password</h2>
              <p>Nobody can reset your vault for you, so you get the means to do it yourself.</p>
            </div>
            <ul className={s.safety}>
              {SAFETY.map(([art, title, text]) => (
                <li key={title}>
                  <img src={art} width={400} height={400} alt="" loading="lazy" />
                  <h3>{title}</h3>
                  <p>{text}</p>
                </li>
              ))}
            </ul>
          </div>
        </section>

        <section className={s.section} id="all" aria-labelledby="all-title">
          <div className={s.container}>
            <h2 id="all-title">Everything in UrKey today</h2>
            <div className={s.all}>
              {ALL.map(([Icon, area, lines]) => (
                <details key={area}>
                  <summary>
                    <Icon size={26} aria-hidden="true" />
                    <span>
                      <strong>{area}</strong>
                      <span className={s.dim}>{lines.length} features</span>
                    </span>
                    <ChevronDown size={18} aria-hidden="true" />
                  </summary>
                  <ul>
                    {lines.map((l) => (
                      <li key={l}>{l}</li>
                    ))}
                  </ul>
                </details>
              ))}
            </div>
          </div>
        </section>

        <Source />

        <section className={s.startSection} id="start" aria-labelledby="start-title">
          <div className={s.startPanel}>
            <h2 id="start-title">Start in three steps</h2>
            <p>A few minutes and one sheet of paper.</p>
            <button type="button" className={s.solid} onClick={() => onStart(first)}>
              Set up your vault
            </button>
            <ol className={s.steps}>
              {STEPS.map(([art, title, text]) => (
                <li key={title}>
                  <img src={art} width={400} height={400} alt="" loading="lazy" />
                  <h3>{title}</h3>
                  <p>{text}</p>
                </li>
              ))}
            </ol>
          </div>
        </section>

        <section className={`${s.blue} ${s.closing}`} aria-labelledby="closing-title">
          <div className={s.container}>
            <h2 id="closing-title">
              Already set up? <span>Your vault is one sign-in away.</span>
            </h2>
            <button type="button" className={s.pill} onClick={() => onStart("signin")}>
              Sign in <ArrowRight size={18} aria-hidden="true" />
            </button>
          </div>
        </section>
      </main>

      <MotionToggle paused={paused} onToggle={() => setPaused(!paused)} />

      <footer className={s.footer}>
        <div className={s.container}>
          <a className={s.brand} href="#top" aria-label="UrKey, back to the top">
            <BrandMark size={32} /> <Wordmark />
          </a>
          <nav aria-label="Footer">
            {NAV.map(([label, href]) => (
              <a key={href} href={href}>
                {label}
              </a>
            ))}
            <a href="#source">Releases</a>
            <a href={REPO} rel="noopener noreferrer">
              GitHub
            </a>
          </nav>
          <p>Version {__APP_VERSION__}, alpha. For test data only until the independent review is done.</p>
        </div>
      </footer>
    </div>
  );
}
