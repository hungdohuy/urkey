/**
 * The landing page on a phone (ux/screens.md §3.1): short sections, cards to swipe, details in sheets
 * and a bar at the thumb. The words come from content.tsx, the same as on the wide page.
 */
import { ArrowRight, ChevronRight, Cloud, Eye, KeyRound, LayoutGrid, LockKeyhole, Pause, Play, ShieldCheck, Smartphone, Sparkles, X, type LucideIcon } from "lucide-react";
import { useCallback, useEffect, useRef, useState, type PointerEvent, type ReactNode } from "react";
import { BrandMark, Button, TypeTile, Wordmark } from "../ui/kit";
import { ALL, DMG, FACTS, GitHubMark, HOMES, KNOWS, Phrase, QUANTUM, RELEASE, REPO, ReleaseCard, Ribbons, SAFETY, STEPS, type Props } from "./content";
import { GuideSheet, guideTitle } from "./guides";
import s from "./landing.module.css";
import p from "./phone.module.css";
import { CodesScene, HarvestFrame, type HomeKind, Hub, KeyRecipe, SshScene, VaultScene } from "./scenes";

type SheetId = HomeKind | "server" | "quantum" | "recipe" | "all" | "source";

/** One sheet at a time. It has a history entry, so the phone's Back closes it instead of leaving the page. */
function useSheet() {
  const [sheet, setSheet] = useState<{ id: SheetId; open: boolean }>({ id: "server", open: false });
  const then = useRef<(() => void) | null>(null);
  useEffect(() => {
    const onPop = () => {
      setSheet((x) => ({ ...x, open: false }));
      const next = then.current;
      then.current = null;
      if (next !== null) setTimeout(next); // after the browser has put the scroll position back
    };
    window.addEventListener("popstate", onPop);
    return () => window.removeEventListener("popstate", onPop);
  }, []);
  const show = useCallback((id: SheetId) => {
    history.pushState({ urkeySheet: true }, "");
    setSheet({ id, open: true });
  }, []);
  const close = useCallback(
    (next?: () => void) => {
      if (!sheet.open) return;
      then.current = next ?? null;
      setSheet({ ...sheet, open: false });
      history.back();
    },
    [sheet],
  );
  return { sheet, show, close };
}

/** A bottom sheet on the browser's own modal dialog. Closes by its button, a tap outside, a pull down, Escape or Back. */
function Sheet({ open, title, onClose, children }: { open: boolean; title: string; onClose: () => void; children: ReactNode }) {
  const ref = useRef<HTMLDialogElement>(null);
  const heading = useRef<HTMLHeadingElement>(null);
  const from = useRef<number | null>(null);
  useEffect(() => {
    const el = ref.current;
    if (el === null || el.open === open) return;
    if (open) {
      el.style.translate = "";
      el.showModal();
      heading.current?.focus(); // read the title first, and no ring on the close button
    } else el.close();
  }, [open]);
  const pulled = (e: PointerEvent) => (from.current === null ? 0 : Math.max(0, e.clientY - from.current));
  const drop = (e: PointerEvent) => {
    const far = pulled(e) > 90;
    from.current = null;
    ref.current?.style.removeProperty("translate");
    ref.current?.removeAttribute("data-pull");
    if (far) onClose();
  };
  return (
    <dialog ref={ref} className={`${s.page} ${p.sheet}`} aria-labelledby="sheet-title" onClose={onClose} onClick={(e) => e.target === e.currentTarget && onClose()}>
      <div className={p.sheetBox}>
        <div className={p.sheetHead}>
          <div
            className={p.grab}
            onPointerDown={(e) => {
              from.current = e.clientY;
              e.currentTarget.setPointerCapture(e.pointerId);
              ref.current?.setAttribute("data-pull", "");
            }}
            onPointerMove={(e) => {
              if (from.current !== null && ref.current !== null) ref.current.style.translate = `0 ${String(pulled(e))}px`;
            }}
            onPointerUp={drop}
            onPointerCancel={drop}
          >
            <h2 id="sheet-title" ref={heading} tabIndex={-1}>{title}</h2>
          </div>
          <button type="button" className={p.close} aria-label="Close" onClick={onClose}>
            <X size={20} aria-hidden="true" />
          </button>
        </div>
        <div className={p.sheetBody} tabIndex={0} role="group" aria-labelledby="sheet-title">
          {children}
        </div>
      </div>
    </dialog>
  );
}

/** The card a sideways list has stopped at. */
function useSwipe() {
  const ref = useRef<HTMLUListElement>(null);
  const [at, setAt] = useState(0);
  const onScroll = () => {
    const el = ref.current;
    const cards = el === null ? [] : ([...el.children] as HTMLElement[]);
    if (el === null || cards.length < 2) return;
    const step = (cards[1]?.offsetLeft ?? 0) - (cards[0]?.offsetLeft ?? 0);
    const atEnd = el.scrollLeft + el.clientWidth >= el.scrollWidth - 2;
    setAt(atEnd ? cards.length - 1 : Math.round(el.scrollLeft / Math.max(1, step)));
  };
  const go = (i: number) => {
    const el = ref.current;
    const [first, card] = [el?.children[0], el?.children[i]] as (HTMLElement | undefined)[];
    if (el !== null && first !== undefined && card !== undefined) el.scrollTo({ left: card.offsetLeft - first.offsetLeft });
  };
  return { ref, at, onScroll, go };
}

/** Cards to swipe; the next one shows at the edge, and dots say how many there are. */
function Deck({ label, items }: { label: string; items: readonly { key: string; card: ReactNode }[] }) {
  const { ref, at, onScroll } = useSwipe();
  return (
    <>
      <ul ref={ref} className={p.deck} tabIndex={0} aria-label={label} onScroll={onScroll}>
        {items.map(({ key, card }) => (
          <li key={key}>{card}</li>
        ))}
      </ul>
      <div className={p.dots} aria-hidden="true">
        {items.map(({ key }, i) => (
          <i key={key} data-on={i === at || undefined} />
        ))}
      </div>
    </>
  );
}

function Row({ Icon, title, text, badge, onClick }: { Icon: LucideIcon; title: string; text: string; badge?: string; onClick: () => void }) {
  return (
    <li>
      <button type="button" onClick={onClick} aria-haspopup="dialog">
        <Icon size={22} aria-hidden="true" />
        <span>
          <strong>{title}</strong>
          <span className={p.rowText}>{text}</span>
        </span>
        {badge !== undefined && <em>{badge}</em>}
        <ChevronRight size={18} aria-hidden="true" />
      </button>
    </li>
  );
}

/** The same item on both sides. Sample text, not real ciphertext. */
function TwoSides() {
  const [server, setServer] = useState(false);
  return (
    <div className={p.sides}>
      <div className={p.segments} role="group" aria-label="Look at one item">
        <button type="button" aria-pressed={!server} onClick={() => setServer(false)}>
          <Smartphone size={16} aria-hidden="true" /> You see
        </button>
        <button type="button" aria-pressed={server} onClick={() => setServer(true)}>
          <Eye size={16} aria-hidden="true" /> Server sees
        </button>
      </div>
      <div className={p.faces} aria-live="polite">
        <div className={p.face} hidden={server}>
          <div className={p.faceItem}>
            <TypeTile type="login" title="Example Bank" />
            <span>
              <strong>Example Bank</strong>
              <span className={p.rowText}>alice@example.test</span>
            </span>
          </div>
          <dl>
            <div>
              <dt>Password</dt>
              <dd>blue-canoe-42</dd>
            </div>
            <div>
              <dt>One-time code</dt>
              <dd>318 204</dd>
            </div>
          </dl>
        </div>
        <div className={`${p.face} ${p.faceServer}`} hidden={!server}>
          <span className={s.srOnly}>Unreadable bytes:</span>
          <code>9f 3c a1 7e 04 d8 5b 62 e7 19 c0 4a 71 0e dc 98 46 aa 1f 53 c7 e2 08 b9 2a 95 5e c4 d0 7b 16 ea 39 82 6f 0c 21 74 cd 4f 90 6b ae 13 d5 48 fc 27</code>
        </div>
      </div>
    </div>
  );
}

const TOUR = [
  { tab: "Vault", art: <VaultScene />, title: "Logins, notes and SSH keys", text: "Find it, copy it, done. Strong passwords are built in." },
  { tab: "Codes", art: <CodesScene />, title: "One-time codes, no second app", text: "Scan once. For your most important accounts, a separate device or a security key is safer." },
  { tab: "Apps", art: <Hub />, title: "In sync where you work", text: "The Mac and iPhone apps are still in private testing." },
  { tab: "SSH", art: <SshScene />, title: "An SSH agent that asks first", text: "On the Mac, you see which app wants which key." },
] as const;

function Tour() {
  const { ref, at, onScroll, go } = useSwipe();
  return (
    <>
      <div className={p.tourTabs} role="group" aria-label="Choose a feature">
        {TOUR.map(({ tab }, i) => (
          <button key={tab} type="button" aria-pressed={i === at} onClick={() => go(i)}>
            {tab}
          </button>
        ))}
      </div>
      <ul ref={ref} className={`${p.deck} ${p.tour}`} tabIndex={0} aria-label="Features" onScroll={onScroll}>
        {TOUR.map(({ tab, art, title, text }) => (
          <li key={tab}>
            <div className={p.stage} data-tour={tab}>
              {art}
            </div>
            <h3>{title}</h3>
            <p>{text}</p>
          </li>
        ))}
      </ul>
    </>
  );
}

const BAR = [
  ["security", "Privacy", ShieldCheck],
  ["features", "Features", LayoutGrid],
  ["hosting", "Hosting", Cloud],
] as const;

/** Where you are, and "Sign in" at the thumb. Hidden while the first screen shows the same buttons. */
function Bar({ paused, onPause, onSignIn }: { paused: boolean; onPause: () => void; onSignIn: () => void }) {
  const [here, setHere] = useState("top");
  useEffect(() => {
    if (typeof IntersectionObserver !== "function") return;
    const seen = new IntersectionObserver((all) => all.forEach((e) => e.isIntersecting && setHere(e.target.getAttribute("data-place") ?? "")), { rootMargin: "-45% 0px -54% 0px" });
    document.querySelectorAll("[data-place]").forEach((el) => seen.observe(el));
    return () => seen.disconnect();
  }, []);
  return (
    <nav className={p.bar} aria-label="Main" data-off={here === "top" || undefined}>
      {BAR.map(([id, label, Icon]) => (
        <a
          key={id}
          href={`#${id}`}
          aria-current={here === id || undefined}
          onClick={(e) => {
            e.preventDefault(); // no history entry: Back leaves the page, not the last tab
            document.getElementById(id)?.scrollIntoView();
          }}
        >
          <Icon size={21} aria-hidden="true" />
          {label}
        </a>
      ))}
      <button type="button" className={p.pause} aria-label={paused ? "Play animations" : "Pause animations"} onClick={onPause}>
        {paused ? <Play size={18} aria-hidden="true" /> : <Pause size={18} aria-hidden="true" />}
      </button>
      <button type="button" className={p.barSignIn} onClick={onSignIn}>
        Sign in
      </button>
    </nav>
  );
}

const TITLES = {
  server: "What the server knows",
  quantum: "Why recorded data stays shut",
  recipe: "How your key is made",
  all: "Everything in UrKey today",
  source: "Read the code, check the release",
} as const;

function SheetContent({ id, onSetup }: { id: SheetId; onSetup: () => void }) {
  if (id === "server")
    return (
      <>
        {[...KNOWS].reverse().map(([Icon, title, lines]) => (
          <section key={title} className={p.lines}>
            <h3>
              <Icon size={18} aria-hidden="true" /> {title}
            </h3>
            <ul>
              {lines.map(([LineIcon, l]) => (
                <li key={l}>
                  <LineIcon size={18} aria-hidden="true" /> {l}
                </li>
              ))}
            </ul>
          </section>
        ))}
        <p>In a browser, the app itself comes from a server, so you also trust whoever runs that one. The Mac, iPhone and terminal apps load no code from it once they are installed.</p>
      </>
    );
  if (id === "quantum")
    return (
      <>
        {QUANTUM.map(([, title, text]) => (
          <section key={title}>
            <h3>{title}</h3>
            <p>{text}</p>
          </section>
        ))}
      </>
    );
  if (id === "recipe")
    return (
      <>
        <p>Two secrets make the key, with published algorithms.</p>
        <KeyRecipe />
        <dl className={p.facts}>
          {FACTS.map(([, value, text]) => (
            <div key={value}>
              <dt>{value}</dt>
              <dd>{text}</dd>
            </div>
          ))}
        </dl>
      </>
    );
  if (id === "all")
    return ALL.map(([Icon, area, lines]) => (
      <section key={area} className={p.lines}>
        <h3>
          <Icon size={18} aria-hidden="true" /> {area}
        </h3>
        <ul className={p.plain}>
          {lines.map((l) => (
            <li key={l}>{l}</li>
          ))}
        </ul>
      </section>
    ));
  if (id === "source")
    return (
      <>
        <p>UrKey is open source under the MIT license: the apps, the server, the encryption and the threat model.</p>
        <p className={p.links}>
          <a href={REPO} rel="noopener noreferrer">View on GitHub</a>
          <a href={RELEASE} rel="noopener noreferrer">Release notes</a>
          <a href={`${REPO}/blob/main/LICENSE`} rel="noopener noreferrer">License</a>
        </p>
        <ReleaseCard />
      </>
    );
  return (
    <>
      {id === "hosted" && (
        <Button variant="primary" className={p.sheetAction} onClick={onSetup}>
          Use a setup code
        </Button>
      )}
      <GuideSheet kind={id} />
    </>
  );
}

export function PhoneLanding({ creation, onStart }: Props) {
  const [paused, setPaused] = useState(false);
  const { sheet, show, close } = useSheet();
  const setup = () => onStart(creation === "open" ? "create" : "setup");
  const title = sheet.id in TITLES ? TITLES[sheet.id as keyof typeof TITLES] : guideTitle(sheet.id as HomeKind);
  return (
    <div className={`${s.page} ${p.phone}`} id="top" data-paused={paused || undefined}>
      <main>
        <section className={`${s.hero} ${p.hero}`} data-place="top" aria-labelledby="hero-title">
          <Ribbons />
          <div className={p.top}>
            <span className={s.brand}>
              <BrandMark size={32} /> <Wordmark />
            </span>
            <a href={REPO} rel="noopener noreferrer" aria-label="UrKey on GitHub">
              <GitHubMark size={24} />
            </a>
          </div>
          <h1 id="hero-title" className={s.h1}>
            Only you can open <Phrase />
          </h1>
          <p className={s.heroLead}>
            A <strong>zero-knowledge</strong> password manager. Your vault is encrypted on this device with <strong>post-quantum safe</strong> encryption.
          </p>
          <div className={p.actions}>
            <button type="button" className={p.main} onClick={() => onStart("signin")}>
              Sign in on this device
            </button>
            {creation === "open" && (
              <button type="button" className={p.second} onClick={() => onStart("create")}>
                Create a new vault
              </button>
            )}
            {creation === "setup_code" && (
              <button type="button" className={p.second} onClick={() => onStart("setup")}>
                First time? Use a setup code
              </button>
            )}
            <div className={p.more}>
              <button type="button" className={p.third} onClick={() => onStart("recover")}>
                Use a Recovery Key
              </button>
              <a className={p.third} href={DMG} rel="noopener noreferrer">
                Download for Mac
              </a>
            </div>
          </div>
          <p className={p.alpha}>UrKey is an alpha, and its independent security review is still to come. Use test data only for now.</p>
        </section>

        <section className={p.section} id="security" data-place="security" aria-labelledby="security-title">
          <h2 id="security-title">Zero knowledge: the server can&apos;t open your vault</h2>
          <TwoSides />
          <ul className={p.rows}>
            <Row Icon={Eye} title="What the server knows" text="Your email, device names and sync times" onClick={() => show("server")} />
            <Row Icon={KeyRound} title="How your key is made" text="Master password plus Secret Key" onClick={() => show("recipe")} />
          </ul>
        </section>

        <section className={`${p.section} ${p.night}`} data-place="security" aria-labelledby="quantum-title">
          <h2 id="quantum-title">Harvest now, decrypt later? Not your vault</h2>
          <Deck label="Harvest now, decrypt later" items={[0, 1, 2].map((i) => ({ key: String(i), card: <HarvestFrame at={i} /> }))} />
          <ul className={p.rows}>
            <Row Icon={LockKeyhole} title="Why recorded data stays shut" text="256-bit keys and no key exchange to break" onClick={() => show("quantum")} />
          </ul>
        </section>

        <section className={p.section} id="features" data-place="features" aria-labelledby="features-title">
          <h2 id="features-title">One vault for all of it</h2>
          <Tour />
          <ul className={p.rows}>
            <Row Icon={Sparkles} title="Everything in UrKey today" text={`${String(ALL.reduce((n, [, , lines]) => n + lines.length, 0))} features in ${String(ALL.length)} areas`} onClick={() => show("all")} />
          </ul>
        </section>

        <section className={`${p.section} ${p.tint}`} id="hosting" data-place="hosting" aria-labelledby="hosting-title">
          <h2 id="hosting-title">Choose where your vault lives</h2>
          <p>Same encryption everywhere. Tap one for its steps.</p>
          <ul className={p.rows}>
            {HOMES.map(({ kind, Icon, name, status, short }) => (
              <Row key={kind} Icon={Icon} title={name} text={short} {...(status === "Available" ? {} : { badge: status })} onClick={() => show(kind)} />
            ))}
          </ul>
        </section>

        <section className={p.section} data-place="" aria-labelledby="recovery-title">
          <h2 id="recovery-title">Ready for a lost phone or a forgotten password</h2>
          <Deck
            label="When something goes wrong"
            items={SAFETY.map(([art, name, text]) => ({
              key: name,
              card: (
                <div className={p.safety}>
                  <img src={art} width={400} height={400} alt="" loading="lazy" />
                  <h3>{name}</h3>
                  <p>{text}</p>
                </div>
              ),
            }))}
          />
        </section>

        <section className={`${p.section} ${p.tint}`} data-place="" aria-labelledby="start-title">
          <h2 id="start-title">Start in three steps</h2>
          <ol className={p.steps}>
            {STEPS.map(([art, name, text]) => (
              <li key={name}>
                <img src={art} width={400} height={400} alt="" loading="lazy" />
                <h3>{name}</h3>
                <p>{text}</p>
              </li>
            ))}
          </ol>
          <button type="button" className={`${s.solid} ${p.wide}`} onClick={setup}>
            Set up your vault <ArrowRight size={18} aria-hidden="true" />
          </button>
        </section>
      </main>

      <footer className={p.footer} data-place="">
        <button type="button" onClick={() => show("source")} aria-haspopup="dialog">
          Read the code, check the release
        </button>
        <a href={REPO} rel="noopener noreferrer">
          GitHub
        </a>
        <p>Version {__APP_VERSION__}, alpha. For test data only until the independent review is done.</p>
      </footer>

      <Bar paused={paused} onPause={() => setPaused(!paused)} onSignIn={() => onStart("signin")} />
      <Sheet open={sheet.open} title={title} onClose={() => close()}>
        <SheetContent id={sheet.id} onSetup={() => close(() => onStart("setup"))} />
      </Sheet>
    </div>
  );
}
