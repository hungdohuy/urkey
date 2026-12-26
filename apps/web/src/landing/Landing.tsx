/**
 * Landing page with the sign-in panel (ux/screens.md §3.1). Shown while this browser holds no account.
 * Plain React and CSS from our own origin: no third-party request, no tracking (R-SEC-11, CSP).
 * Every claim here must be true of the shipped code; numbers come from the crypto design.
 */
import { ArrowRight, Check, ChevronDown, CloudOff, Code, Download, Fingerprint, Menu, PanelTop, Pause, Play, QrCode, RefreshCw, Search, ShieldCheck, SquareTerminal, Star, Tag, TextCursorInput, Waypoints, X, type LucideIcon } from "lucide-react";
import { useEffect, useState, useSyncExternalStore } from "react";
import { BrandMark, Button, Wordmark } from "../ui/kit";
import { ALL, DMG, FACTS, HOMES, KNOWS, Phrase, QUANTUM, RELEASE, REPO, ReleaseCard, Ribbons, SAFETY, STEPS, type Props, type StartMode } from "./content";
import { Guides } from "./guides";
import welcomeArt from "./img/welcome.webp";
import s from "./landing.module.css";
import { PhoneLanding } from "./PhoneLanding";
import { CodesScene, GeneratorScene, Harvest, HomeMap, type HomeKind, Hub, Journey, KeyRecipe, SshScene, VaultScene } from "./scenes";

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

function Source() {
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
        <ReleaseCard />
      </div>
    </section>
  );
}

/** Moving pictures run for longer than 5 s, so one button stops them all (WCAG 2.2.2). Hidden with reduced motion: nothing moves then. */
function MotionToggle({ paused, onToggle }: { paused: boolean; onToggle: () => void }) {
  return (
    <button type="button" className={s.motion} aria-label={paused ? "Play animations" : "Pause animations"} title={paused ? "Play animations" : "Pause animations"} onClick={onToggle}>
      {paused ? <Play size={18} aria-hidden="true" /> : <Pause size={18} aria-hidden="true" />}
    </button>
  );
}

/** A phone, upright or on its side. It gets its own page, not the wide one squeezed (screens.md §3.1). */
const PHONE = "(max-width: 639px), (max-height: 480px) and (pointer: coarse)";
const phoneQuery = () => (typeof window.matchMedia === "function" ? window.matchMedia(PHONE) : null);
const watchPhone = (changed: () => void) => {
  const query = phoneQuery();
  query?.addEventListener("change", changed);
  return () => query?.removeEventListener("change", changed);
};

export function Landing(props: Props) {
  const phone = useSyncExternalStore(watchPhone, () => phoneQuery()?.matches ?? false);
  return phone ? <PhoneLanding {...props} /> : <WideLanding {...props} />;
}

function WideLanding({ creation, onStart }: Props) {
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
            <Guides kind={guide} onKind={setGuide} />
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
