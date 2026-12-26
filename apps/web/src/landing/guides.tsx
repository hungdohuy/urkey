/**
 * "Set it up, step by step": one short guide per place a vault can live (ux/screens.md §3.1).
 * Commands and button names must match README.md, docs/operations/ and the apps.
 */
import { BookOpen, Bot, Check, Cloud, CloudCog, Container, Copy, HardDrive, Info, type LucideIcon } from "lucide-react";
import { useEffect, useRef, useState, type KeyboardEvent, type ReactNode } from "react";
import { AGENT_GUIDE, DMG, INSTALL_APP, INSTALL_URK, REPO } from "./content";
import download from "./download.json";
import g from "./guides.module.css";
import { HomeMap, type HomeKind } from "./scenes";

type Step = { title: string; text?: ReactNode; code?: string };
type Guide = { kind: HomeKind; Icon: LucideIcon; tab: string; title: string; needs: readonly string[]; steps: readonly Step[]; notes: readonly string[]; agent: string; doc?: string };

const FIRST_TIME = "First time on this server? Use a setup code";
/** The API this web app talks to, as in core/worker.ts. */
const SERVER = (import.meta.env.VITE_API_ORIGIN as string | undefined) ?? "http://localhost:8787";
/** `agent` names sections of public/agent-install.md. */
const agentPrompt = (part: string) => `Install UrKey for me. First read ${AGENT_GUIDE} and keep to its rules. Then follow ${part} Never ask me for a password, key or setup code: tell me when to type them myself.`;
const terminalStep = (server: string): Step => ({
  title: "Add the terminal command, if you like",
  text: <>For a Mac. The installer checks the download and says what to do if your shell can&apos;t find <code>urk</code>.</>,
  code: `${INSTALL_URK}\nurk init --server ${server}\nurk login --email you@example.com`,
});
const CLONE = "git clone https://github.com/hungdohuy/urkey.git\ncd urkey";

const GUIDES: readonly Guide[] = [
  {
    kind: "hosted", Icon: Cloud, tab: "Hosted by UrKey", title: "Join with a setup code",
    needs: ["A setup code from the person who invited you", "A browser on your computer or phone"],
    steps: [
      { title: "Open the address in your invitation", text: <>Choose <b>{FIRST_TIME}</b>.</> },
      { title: "Enter your email and the code", text: "You sign in with this email later. If the code was made for one email, use that one." },
      { title: "Choose a master password", text: "Make it long and use it nowhere else. It never leaves your device." },
      { title: "Save your Emergency Kit", text: "Print it or keep it offline. It holds your Secret Key and your Recovery Key." },
      { title: "Add your other devices", text: "Sign in there with your email, your master password and the Secret Key from the kit." },
      { title: "Use the Mac app, if you like", text: <><a href={DMG} rel="noopener noreferrer">Download it</a>, or paste this into a terminal. Then sign in the same way: it already knows this server.</>, code: INSTALL_APP },
      terminalStep(SERVER),
    ],
    agent: `"Terminal command" with the server ${SERVER}, and "Mac app" if I want the app.`,
    notes: ["On a phone, add the page to your home screen to open it like an app."],
  },
  {
    kind: "cloudflare", Icon: CloudCog, tab: "Cloudflare", title: "Run it on your Cloudflare account",
    needs: ["A Cloudflare account with a domain on it", "Node.js 22.23 or newer, pnpm, Rust and the WebAssembly tools"],
    steps: [
      { title: "Get the code and its tools ready", text: <><code>scripts/dev.sh doctor</code> shows what is missing.</>, code: `${CLONE}\nscripts/dev.sh setup` },
      { title: "Sign in to Cloudflare and make the database", text: "The third command shows your account id: put it into the fourth. Note the database id it prints.", code: "cd cloud/workers/api\npnpm exec cf auth login\npnpm exec cf auth whoami\nCLOUDFLARE_ACCOUNT_ID=YOUR_ACCOUNT_ID pnpm exec cf d1 create --name urkey\ncd ../../.." },
      { title: "Fill in your settings", text: <>Put both ids and two addresses on your domain into <code>deploy.env</code>, one for the app and one for the API. Choose the API address for good.</>, code: "cp deploy.env.example deploy.env" },
      { title: "Deploy", text: <>The first command is a dry run. Use <code>--first</code> only once.</>, code: "scripts/deploy.sh check\nscripts/deploy.sh migrate\nscripts/deploy.sh api --first\nscripts/deploy.sh app" },
      { title: "Make a setup code and open your app", text: <>This one works for five accounts. On your app&apos;s address choose <b>{FIRST_TIME}</b>.</>, code: "scripts/deploy.sh admin code add --accounts 5" },
      terminalStep("https://YOUR_API_ADDRESS"),
    ],
    agent: '"Cloudflare".',
    notes: ["In the Mac app, turn on Use my own server and enter your API address.", "Turn on Always Use HTTPS for your domain in Cloudflare."],
    doc: `${REPO}/blob/main/docs/operations/deploy.md`,
  },
  {
    kind: "docker", Icon: Container, tab: "Docker", title: "Run it on your own machine",
    needs: ["Docker with Compose v2", "A few minutes for the first build"],
    steps: [
      { title: "Get the code", code: CLONE },
      { title: "Start the server and the web app", code: "docker compose up -d --build" },
      { title: "Make a setup code", text: "This one works for five accounts, with any email.", code: "docker compose exec api urkey-admin code add --accounts 5" },
      { title: "Create your vault", text: <>Open <code>http://localhost:8080</code> and choose <b>{FIRST_TIME}</b>. Then choose a master password and save your Emergency Kit.</> },
      { title: "Connect the Mac app, if you like", text: <>On the same Mac, install it. Then sign in, turn on <b>Use my own server</b> and enter <code>http://localhost:8787</code>.</>, code: INSTALL_APP },
      terminalStep("http://localhost:8787"),
    ],
    agent: '"Docker".',
    notes: ["This works on one computer. Phones and other computers need HTTPS; the full guide shows how.", "Back up the data volume. The full guide has the commands."],
    doc: `${REPO}/blob/main/docs/operations/selfhost.md`,
  },
  {
    kind: "device", Icon: HardDrive, tab: "This Mac only", title: "Keep it on this Mac, without a server",
    needs: ["A Mac with macOS 26 or newer", "Another disk for encrypted copies"],
    steps: [
      { title: "Install UrKey", text: "Paste this into a terminal. It downloads the app, checks it and puts it into Applications.", code: INSTALL_APP },
      { title: "Or install it by hand", text: <>Download <a href={DMG} rel="noopener noreferrer">{download.file}</a> ({download.megabytes} MB) and check it. The result must be <code>{download.sha256}</code></>, code: `shasum -a 256 ~/Downloads/${download.file}` },
      { title: "Open UrKey", text: <>If you downloaded it by hand, first drag it to Applications. Apple has not notarized this alpha, so macOS can block it at first: if the checksum matched, go to System Settings › Privacy &amp; Security and choose <b>Open Anyway</b>.</> },
      { title: "Choose No server? Keep it on this Mac only", text: "Then choose a master password and save your Emergency Kit." },
      { title: "Save an encrypted copy", text: <>In Settings › Security choose <b>Export an encrypted copy…</b> and keep it on another disk. Do it again after big changes.</> },
    ],
    agent: '"Mac app". I want to use it without a server.',
    notes: ["This Mac has the only copy. If it is lost, only an exported copy brings your vault back.", "The download has no Touch ID unlock yet."],
    doc: `${REPO}/blob/main/docs/operations/release.md`,
  },
];

/** Text to copy: shell commands, or with `prose` a message that wraps and has no "$". */
function Command({ code, label, prose = false }: { code: string; label: string; prose?: boolean }) {
  const [state, setState] = useState<"idle" | "copied" | "failed">("idle");
  useEffect(() => {
    if (state === "idle") return;
    const timer = setTimeout(() => setState("idle"), 2000);
    return () => clearTimeout(timer);
  }, [state]);
  const copy = () => void navigator.clipboard.writeText(code).then(() => setState("copied"), () => setState("failed"));
  const what = prose ? "message" : "commands";
  return (
    <div className={`${g.command} ${prose ? g.prose : ""}`}>
      <pre tabIndex={0} role="group" aria-label={prose ? label : `Commands: ${label}`}>
        <code>
          {code.split("\n").map((line) => (
            <span key={line} className={g.line}>
              {line}
              {"\n"}
            </span>
          ))}
        </code>
      </pre>
      <button type="button" onClick={copy} aria-label={`Copy ${what}: ${label}`}>
        {state === "copied" ? <Check size={16} aria-hidden="true" /> : <Copy size={16} aria-hidden="true" />}
        <span role="status">{state === "copied" ? "Copied" : state === "failed" ? "Select and copy" : ""}</span>
      </button>
    </div>
  );
}

function GuideBody({ guide, open, title, Sub }: { guide: Guide; open: boolean; title?: ReactNode; Sub: "h3" | "h5" }) {
  const { kind, title: name, needs, steps, notes, agent, doc } = guide;
  return (
    <>
      <div className={g.main}>
        {title}
        <div className={g.agent}>
          <Sub>
            <Bot size={20} aria-hidden="true" /> Let your AI agent do it
          </Sub>
          <p>
            Paste this into your coding agent. You type passwords and codes yourself. <a href={`${REPO}/blob/main/apps/web/public/agent-install.md`} rel="noopener noreferrer">What it will do</a>
          </p>
          <Command prose code={agentPrompt(agent)} label="For your AI agent" />
        </div>
        <p className={g.or}>Or do it yourself:</p>
        <ol className={g.steps}>
          {steps.map((step) => (
            <li key={step.title}>
              <Sub>{step.title}</Sub>
              {step.text !== undefined && <p>{step.text}</p>}
              {step.code !== undefined && <Command code={step.code} label={step.title} />}
            </li>
          ))}
        </ol>
      </div>
      <aside className={g.side} aria-label={`Before you start: ${name}`}>
        {open && <HomeMap kind={kind} />}
        <Sub>You need</Sub>
        <ul>
          {needs.map((x) => (
            <li key={x}>
              <Check size={16} aria-hidden="true" /> {x}
            </li>
          ))}
        </ul>
        <Sub>Good to know</Sub>
        <ul>
          {notes.map((x) => (
            <li key={x}>
              <Info size={16} aria-hidden="true" /> {x}
            </li>
          ))}
        </ul>
        {doc !== undefined && (
          <a className={g.doc} href={doc} rel="noopener noreferrer">
            <BookOpen size={16} aria-hidden="true" /> Read the full guide
          </a>
        )}
      </aside>
    </>
  );
}

export const guideTitle = (kind: HomeKind) => GUIDES.find((x) => x.kind === kind)?.title ?? "";

/** One guide by itself, for a phone's sheet; the sheet shows its title. */
export function GuideSheet({ kind }: { kind: HomeKind }) {
  const guide = GUIDES.find((x) => x.kind === kind);
  return guide === undefined ? null : (
    <div className={`${g.guides} ${g.inSheet}`}>
      <GuideBody guide={guide} open Sub="h3" />
    </div>
  );
}

export function Guides({ kind, onKind }: { kind: HomeKind; onKind: (kind: HomeKind) => void }) {
  const tabs = useRef<Partial<Record<HomeKind, HTMLButtonElement | null>>>({});
  const at = Math.max(0, GUIDES.findIndex((x) => x.kind === kind));
  const onKeyDown = (e: KeyboardEvent) => {
    const to = { ArrowRight: at + 1, ArrowLeft: at - 1, Home: 0, End: GUIDES.length - 1 }[e.key];
    const next = to === undefined ? undefined : GUIDES[(to + GUIDES.length) % GUIDES.length];
    if (next === undefined) return;
    e.preventDefault();
    onKind(next.kind);
    tabs.current[next.kind]?.focus();
  };
  return (
    <div className={g.guides} id="guides">
      <h3 className={g.heading}>Set it up, step by step</h3>
      <div className={g.tabs} role="tablist" aria-label="Where your vault lives" onKeyDown={onKeyDown}>
        {GUIDES.map(({ kind: k, Icon, tab }) => (
          <button key={k} ref={(el) => void (tabs.current[k] = el)} type="button" role="tab" id={`guide-tab-${k}`} aria-controls={`guide-${k}`} aria-selected={k === kind} tabIndex={k === kind ? 0 : -1} onClick={() => onKind(k)}>
            <Icon size={18} aria-hidden="true" /> {tab}
          </button>
        ))}
      </div>
      {GUIDES.map((guide) => (
        <div key={guide.kind} className={g.panel} role="tabpanel" id={`guide-${guide.kind}`} aria-labelledby={`guide-tab-${guide.kind}`} hidden={guide.kind !== kind}>
          <GuideBody guide={guide} open={guide.kind === kind} title={<h4>{guide.title}</h4>} Sub="h5" />
        </div>
      ))}
    </div>
  );
}
