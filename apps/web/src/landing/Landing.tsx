/**
 * Landing page with the sign-in panel (ux/screens.md §3.1). Shown while this browser holds no account.
 * Plain React and CSS from our own origin: no third-party request, no tracking (R-SEC-11, CSP).
 * Every claim here must be true of the shipped code; numbers come from the crypto design.
 */
import {
  ArrowRight, Check, Cloud, CloudCog, CloudOff, Code, Container, Eye, EyeOff, Fingerprint, Globe, HardDrive, KeyRound, Laptop, Menu, PanelTop, QrCode, ShieldCheck, Smartphone, SquareTerminal, Tag, TextCursorInput, Unplug, Waypoints, X,
} from "lucide-react";
import { useEffect, useState, type ReactNode } from "react";
import { BrandMark, Button, TypeTile, Wordmark } from "../ui/kit";
import { installedRelease } from "../sw/register";
import kitArt from "./img/kit.webp";
import sshArt from "./img/sshprompt.webp";
import syncArt from "./img/sync.webp";
import welcomeArt from "./img/welcome.webp";
import s from "./landing.module.css";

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

function Checks({ children }: { children: ReactNode[] }) {
  return (
    <ul className={s.checks}>
      {children.map((c, i) => (
        <li key={i}>
          <Check size={18} aria-hidden="true" />
          <span>{c}</span>
        </li>
      ))}
    </ul>
  );
}

/** One fake login, readable on the device and as stored by the server. The hex is sample text, not real ciphertext. */
function TwoViews() {
  return (
    <div className={s.views} role="img" aria-label="The same login twice: readable on your device, unreadable bytes on the server.">
      <div className={s.view}>
        <span className={s.viewLabel}>On your device</span>
        <div className={s.viewItem}>
          <TypeTile type="login" title="Example Bank" />
          <span>
            <strong>Example Bank</strong>
            <span className={s.dim}>alice@example.test</span>
          </span>
        </div>
      </div>
      <div className={`${s.view} ${s.viewServer}`}>
        <span className={s.viewLabel}>On the server</span>
        <code>
          9f 3c a1 7e 04 d8 5b 62 e7 19 c0 4a 8d f6 23 b5 71 0e dc 98 46 aa 1f 53 c7 e2 08 b9 64 3d f1 87 2a 95 5e c4 d0 7b 16 ea 39 82 6f 0c b3 58 e5 9a 21 74 cd 4f
        </code>
      </div>
    </div>
  );
}

/** The countdown of a one-time code, standing still: `left` of 30 seconds. */
function Ring({ left }: { left: number }) {
  return (
    <svg viewBox="0 0 36 36" width="26" height="26">
      <circle cx="18" cy="18" r="15" className={s.ringBack} />
      <circle cx="18" cy="18" r="15" className={s.ring} pathLength="30" strokeDasharray={`${String(left)} 30`} />
    </svg>
  );
}

/** Sample codes; none belongs to a real account. */
function CodesPreview() {
  const rows = [
    ["Example Bank", "alice", "318 204"],
    ["Mail", "alice@example.test", "492 039"],
    ["Code hosting", "alice-dev", "770 156"],
  ] as const;
  return (
    <div className={s.codes} role="img" aria-label="Three logins, each with its current six-digit code and the time it has left.">
      {rows.map(([title, sub, code]) => (
        <div key={title} className={s.codeRow}>
          <TypeTile type="login" title={title} />
          <span className={s.codeName}>
            <strong>{title}</strong>
            <span className={s.dim}>{sub}</span>
          </span>
          <span className={s.code}>
            {code} <Ring left={21} />
          </span>
        </div>
      ))}
      <div className={s.codeAdd}>
        <QrCode size={22} aria-hidden="true" /> Add a code from a setup link or QR image
      </div>
    </div>
  );
}

function VaultPreview() {
  const rows = [
    ["login", "Example Bank", "alice"],
    ["login", "Mail", "alice@example.test"],
    ["ssh_key", "Build server", "ssh-ed25519"],
    ["note", "Wi-Fi at home", "Secure note"],
  ] as const;
  return (
    <div className={s.preview} role="img" aria-label="The vault: a list of logins, SSH keys and notes beside an open login with its hidden password and a one-time code.">
      <div className={s.previewList}>
        {rows.map(([type, title, sub]) => (
          <div key={title} className={`${s.previewRow} ${title === "Mail" ? s.previewOn : ""}`}>
            <TypeTile type={type} title={title} />
            <span>
              <strong>{title}</strong>
              <span className={s.dim}>{sub}</span>
            </span>
          </div>
        ))}
      </div>
      <div className={s.previewDetail}>
        <strong className={s.previewTitle}>Mail</strong>
        <span className={s.fieldLabel}>Username</span>
        <span>alice@example.test</span>
        <span className={s.fieldLabel}>Password</span>
        <span className={s.mono}>••••••••••••</span>
        <span className={s.fieldLabel}>One-time code</span>
        <span className={s.code}>
          492 039
          <Ring left={21} />
        </span>
      </div>
    </div>
  );
}

const PLACES = [
  [Globe, "Web app"],
  [Laptop, "Mac app"],
  [Smartphone, "iPhone app"],
  [TextCursorInput, "iPhone AutoFill"],
  [PanelTop, "Mac menu bar"],
  [Fingerprint, "Touch ID, Face ID"],
  [SquareTerminal, "Command line"],
  [Waypoints, "SSH agent"],
  [CloudOff, "Works offline"],
] as const;

/**
 * Where a vault can live. This must match the code: "This device" is in the Mac app only (ADR 0027 §7),
 * and the synced folder (§3) is not built.
 */
const HOMES = [
  {
    Icon: Cloud,
    name: "Hosted by UrKey",
    status: "By invitation",
    text: "We run the server. You sign in and your devices stay in sync.",
    rows: [["Run by", "UrKey"], ["You need", "An invitation with a setup code"], ["Works with", "Web, Mac, iPhone, terminal"]],
  },
  {
    Icon: CloudCog,
    name: "Your Cloudflare account",
    status: "Available",
    text: "Deploy the server and the web app to your own account with the included script.",
    rows: [["Run by", "You, on Cloudflare"], ["You need", "A Cloudflare account and a domain"], ["Works with", "Web, Mac, iPhone, terminal"]],
  },
  {
    Icon: Container,
    name: "Docker",
    status: "Available",
    text: "Run the same server and web app on your own machine with Docker Compose.",
    rows: [["Run by", "You, on your hardware"], ["You need", "Docker, and HTTPS to reach it from other devices"], ["Works with", "Web, Mac, iPhone, terminal"]],
  },
  {
    Icon: HardDrive,
    name: "This device",
    status: "Available",
    text: "No server, no account, no email. Your Mac has the only copy, so save encrypted copies elsewhere. Sync through iCloud Drive or Dropbox is planned.",
    rows: [["Run by", "Nobody, it is a local vault"], ["You need", "The Mac app, built from source for now"], ["Works with", "Mac"]],
  },
] as const;

/** What a server holds and what it never gets (threat model §7). Keep both lists complete and true. */
const KNOWS = [
  [EyeOff, "The server never gets", ["Your master password, Secret Key or Recovery Key", "Titles, websites, usernames, passwords and notes", "The secrets behind your one-time codes and SSH keys", "Your tags, favorites and searches"]],
  [Eye, "The server can see", ["Your email address", "Your devices: name, type and app version", "How many items you have and their rough size", "When you sync or change keys and devices, and your IP address"]],
] as const;

/** Vault encryption only. Sign-in is not post-quantum (ADR 0029, proposed), and the page says so. */
const QUANTUM = [
  [KeyRound, "256-bit keys", "Every item has its own random key. Against 256 bits, even the best known quantum attack stays out of reach."],
  [Unplug, "No key exchange to break", "Vault keys never travel under public-key encryption. A recording of your connection doesn't hold a key to your vault."],
  [ShieldCheck, "More than a password", "A random 128-bit Secret Key is mixed into your password on your device. Guessing your password isn't enough to open a stolen copy of the server's data."],
] as const;

const FACTS = [
  ["128-bit", "Secret Key, made on your device and needed on every new one"],
  ["64 MiB", "of memory for each guess at your master password"],
  ["30 seconds", "until the Mac app clears a password you copied"],
  ["Zero", "trackers, ads and third-party scripts"],
] as const;

const SAFETY = [
  "A printable Emergency Kit with your Recovery Key",
  "Remove a lost device, then change the vault key",
  "Two edits of one item: compare them and keep either, or both",
  "An activity list of new devices and key changes",
  "An auto-lock you set, from one minute to an hour",
];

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
          <p>UrKey is open source under the MIT license: the encryption core, the apps, the server and the design documents, including the threat model.</p>
          <div className={s.sourceLinks}>
            <a className={s.repoButton} href={REPO} rel="noopener noreferrer">
              <Code size={18} aria-hidden="true" /> View on GitHub
            </a>
            <a className={s.repoLink} href={`${REPO}/releases`} rel="noopener noreferrer">
              Releases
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
              <dd>{__APP_VERSION__}, alpha</dd>
            </div>
            <div>
              <dt>Downloads</dt>
              <dd>None yet. You build the Mac, iPhone and terminal apps from source.</dd>
            </div>
            <div>
              <dt>Release hash of this web app</dt>
              <dd>
                <code>{release === "" ? "Reading…" : release}</code>
              </dd>
            </div>
          </dl>
          <p className={s.small}>After you sign in, Settings › About shows the same hash. This page always updates itself. Once your vault is in this browser, a new release waits until you approve it.</p>
        </div>
      </div>
    </section>
  );
}

/** Everything that is built today, by area. Add a line only when the feature ships. */
const ALL = [
  ["Vault", ["Logins, secure notes and SSH keys", "Your own fields, and several websites per login", "Tags, favorites, search and sorting", "Encrypted export and restore"]],
  ["Passwords and codes", ["Random passwords, 8 to 64 characters", "Passphrases, 4 to 10 words", "One-time codes with a countdown", "Hidden until you ask, then hidden again"]],
  ["Sync and devices", ["Edit offline, sync later", "Both versions kept when edits clash", "See and remove your devices", "Notices about new devices and changed keys"]],
  ["Security", ["Zero-knowledge server", "Post-quantum safe vault encryption", "Master password plus Secret Key", "Auto-lock and lock now", "Change your password, Secret Key, Recovery Key or vault key", "With a vault in it, the web app asks before it updates"]],
  ["Mac", ["Unlock with Touch ID", "Search and copy from the menu bar", "SSH agent that asks, with apps you approve", "Copied passwords clear after 30 seconds"]],
  ["iPhone", ["Unlock with Face ID or Touch ID", "AutoFill for passwords and codes", "Scan QR codes with the camera", "Copy countdown on the Lock Screen"]],
  ["Terminal", ["Find and copy items with urk", "Passwords, codes and public keys", "SSH agent for ssh and git", "Export and restore"]],
  ["Your server", ["Cloudflare or Docker Compose", "No public sign-up, only setup codes", "Stores data it cannot read", "No trackers and no ads"]],
] as const;

const STEPS = [
  ["Get a setup code", "UrKey servers have no public sign-up. The person who runs yours sends you a code that works once."],
  ["Choose a master password", "It never leaves your device, so nobody can reset it for you."],
  ["Save your Emergency Kit", "Print it or store it offline. It holds the keys for a new device and for a forgotten password."],
] as const;

export function Landing({ creation, onStart }: Props) {
  const first: StartMode = creation === "open" ? "create" : "setup";
  return (
    <div className={s.page} id="top">
      <Header onStart={onStart} />
      <main>
        <div className={s.hero}>
          <Ribbons />
          <div className={`${s.container} ${s.heroGrid}`}>
            <div>
              <h1 className={s.h1}>
                Only you can open <Phrase />
              </h1>
              <p className={s.heroLead}>UrKey is a <strong>zero-knowledge</strong> password manager. Your vault is encrypted on this device with <strong>post-quantum safe</strong> encryption, and the server only stores data it can&apos;t read.</p>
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
          <div className={`${s.container} ${s.split}`}>
            <div>
              <h2 id="security-title">Zero knowledge: the server can&apos;t open your vault</h2>
              <p>Everything in your vault is encrypted on your device. Opening it takes your master password and a Secret Key, and the server never receives either. Whoever runs the server can&apos;t read your vault, and neither can someone who steals its data.</p>
            </div>
            <TwoViews />
          </div>
          <div className={`${s.container} ${s.knows}`}>
            {KNOWS.map(([Icon, title, lines]) => (
              <div key={title}>
                <h3>
                  <Icon size={20} aria-hidden="true" /> {title}
                </h3>
                <ul>
                  {lines.map((l) => (
                    <li key={l}>{l}</li>
                  ))}
                </ul>
              </div>
            ))}
          </div>
          <div className={s.container}>
            <p className={s.small}>In a browser, the app itself comes from a server, so you also trust whoever runs that one. The Mac, iPhone and terminal apps don&apos;t load their code that way.</p>
          </div>
        </section>

        <section className={`${s.section} ${s.night}`} id="quantum" aria-labelledby="quantum-title">
          <div className={s.container}>
            <h2 id="quantum-title">Harvest now, decrypt later? Not your vault</h2>
            <p>Someone can copy encrypted data today and wait for a quantum computer to open it. That threatens public-key encryption, and UrKey doesn&apos;t use any to protect your vault.</p>
            <ul className={s.quantum}>
              {QUANTUM.map(([Icon, title, text]) => (
                <li key={title}>
                  <Icon size={28} aria-hidden="true" />
                  <h3>{title}</h3>
                  <p>{text}</p>
                </li>
              ))}
            </ul>
            <p className={s.notYet}>
              <strong>Not post-quantum yet: signing in.</strong> It uses Ed25519 signatures. A future quantum computer could imitate you to the server, but that wouldn&apos;t decrypt your vault. A post-quantum sign-in is designed and not built yet. SSH keys depend on what the servers you connect to support.
            </p>
          </div>
        </section>

        <section className={s.section} id="features" aria-labelledby="features-title">
          <div className={`${s.container} ${s.split} ${s.artFirst}`}>
            <VaultPreview />
            <div>
              <h2 id="features-title">Logins, notes and SSH keys in one place</h2>
              <p>Find an item and copy its password in two steps. Passwords stay hidden until you ask to see them.</p>
              <Checks>
                {["Strong passwords and passphrases from the built-in generator", "A strength estimate made on your device, never sent anywhere", "Search, tags and favorites, with a shortcut for each common action"]}
              </Checks>
            </div>
          </div>
        </section>

        <section className={`${s.section} ${s.wash}`} id="codes" aria-labelledby="codes-title">
          <div className={`${s.container} ${s.split}`}>
            <div>
              <h2 id="codes-title">Your one-time codes, without a second app</h2>
              <p>UrKey makes the six-digit codes that sites ask for after your password. Each one sits with its login, shows the time it has left and copies in one step.</p>
              <Checks>
                {["Codes work offline and come along to every device", "On the Mac, read the QR code from an image; on iPhone, use the camera", "iPhone AutoFill can fill the code for you"]}
              </Checks>
              <p className={s.small}>Keeping codes and passwords together is convenient, but it puts both behind one lock. For your most important accounts, a separate device or a security key is safer.</p>
            </div>
            <CodesPreview />
          </div>
        </section>

        <section className={`${s.section} ${s.blue}`} id="apps" aria-labelledby="apps-title">
          <div className={`${s.container} ${s.split}`}>
            <div>
              <h2 id="apps-title">Use it where you work</h2>
              <p>
                One vault, in sync across your browser, Mac, iPhone and terminal. The command line tool is called <code>urk</code>.
              </p>
              <p>The Mac and iPhone apps are still in private testing.</p>
            </div>
            <ul className={s.tiles}>
              {PLACES.map(([Icon, label]) => (
                <li key={label}>
                  <Icon size={24} aria-hidden="true" />
                  {label}
                </li>
              ))}
            </ul>
          </div>
        </section>

        <section className={s.section} id="hosting" aria-labelledby="hosting-title">
          <div className={s.container}>
            <div className={s.homesHead}>
              <div>
                <h2 id="hosting-title">Choose where your vault lives</h2>
                <p>Use our server, run your own, or use no server at all. The encryption is the same everywhere, and whoever runs the server can't read your vault.</p>
              </div>
              <img className={s.homesArt} src={syncArt} width={384} height={384} alt="" loading="lazy" />
            </div>
            <ul className={s.homes}>
              {HOMES.map(({ Icon, name, status, text, rows }) => (
                <li key={name}>
                  <div className={s.homeTop}>
                    <Icon size={28} aria-hidden="true" />
                    <span className={s.status}>{status}</span>
                  </div>
                  <h3>{name}</h3>
                  <p>{text}</p>
                  <dl>
                    {rows.map(([k, v]) => (
                      <div key={k}>
                        <dt>{k}</dt>
                        <dd>{v}</dd>
                      </div>
                    ))}
                  </dl>
                </li>
              ))}
            </ul>
            <p className={s.small}>With a server, every device also keeps an encrypted copy that opens offline. To change servers, make an encrypted export and restore it into the new vault.</p>
          </div>
        </section>

        <section className={`${s.section} ${s.wash}`} id="ssh" aria-labelledby="ssh-title">
          <div className={`${s.container} ${s.split} ${s.artFirst}`}>
            <img className={s.art} src={sshArt} width={512} height={512} alt="" loading="lazy" />
            <div>
              <h2 id="ssh-title">An SSH agent that asks first</h2>
              <p>Keep SSH keys in the vault instead of in a folder. On the Mac, UrKey shows which app wants which key before it signs.</p>
              <Checks>
                {["Works with ssh, git push and signed commits", "Approve the apps you trust, so they stop asking", "Require Touch ID for the keys that matter most"]}
              </Checks>
            </div>
          </div>
        </section>

        <section className={s.section} aria-labelledby="facts-title">
          <div className={`${s.container} ${s.split}`}>
            <div>
              <h2 id="facts-title">Hard to guess, quiet by design</h2>
              <p>A stolen copy of the server&apos;s data is useless without your Secret Key. UrKey uses published algorithms: Argon2id, XChaCha20-Poly1305 and Ed25519.</p>
            </div>
            <dl className={s.facts}>
              {FACTS.map(([value, text]) => (
                <div key={value}>
                  <dt>{value}</dt>
                  <dd>{text}</dd>
                </div>
              ))}
            </dl>
          </div>
        </section>

        <section className={`${s.section} ${s.wash}`} id="recovery" aria-labelledby="recovery-title">
          <div className={`${s.container} ${s.split} ${s.artFirst}`}>
            <ul className={s.ruled}>
              {SAFETY.map((t) => (
                <li key={t}>
                  <Check size={18} aria-hidden="true" /> {t}
                </li>
              ))}
            </ul>
            <div>
              <h2 id="recovery-title">Ready for a lost phone or a forgotten password</h2>
              <p>Nobody can reset your vault for you, so UrKey gives you the means to do it yourself.</p>
              <img className={s.artSmall} src={kitArt} width={512} height={512} alt="" loading="lazy" />
            </div>
          </div>
        </section>

        <section className={s.section} id="all" aria-labelledby="all-title">
          <div className={s.container}>
            <h2 id="all-title">Everything in UrKey today</h2>
            <div className={s.all}>
              {ALL.map(([area, lines]) => (
                <div key={area}>
                  <h3>{area}</h3>
                  <ul>
                    {lines.map((l) => (
                      <li key={l}>{l}</li>
                    ))}
                  </ul>
                </div>
              ))}
            </div>
          </div>
        </section>

        <Source />

        <section className={s.startSection} id="start" aria-labelledby="start-title">
          <div className={s.startPanel}>
            <h2 id="start-title">Start in three steps</h2>
            <p>Setting up takes a few minutes and one sheet of paper.</p>
            <button type="button" className={s.solid} onClick={() => onStart(first)}>
              Set up your vault
            </button>
            <ol className={s.steps}>
              {STEPS.map(([title, text]) => (
                <li key={title}>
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
