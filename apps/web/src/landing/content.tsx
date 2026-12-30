/**
 * What the landing page says, shared by its wide layout (Landing.tsx) and its phone layout (PhoneLanding.tsx).
 * Every claim here must be true of the shipped code; numbers come from the crypto design.
 */
import { AtSign, Clock, Cloud, CloudCog, Container, Eye, EyeOff, Globe, HardDrive, Hash, KeyRound, Laptop, Lock, RefreshCw, Server, ShieldCheck, Smartphone, SquareTerminal, Tag, Timer, Waypoints } from "lucide-react";
import { useEffect, useState } from "react";
import { installedRelease } from "../sw/register";
import download from "./download.json";
import conflictArt from "./img/conflict.webp";
import createArt from "./img/create.webp";
import removedArt from "./img/device-removed.webp";
import kitArt from "./img/kit.webp";
import lockedArt from "./img/locked.webp";
import eventsArt from "./img/no-events.webp";
import waitArt from "./img/wait.webp";
import s from "./landing.module.css";
import { BitKey, ClipboardArt, MemoryArt, NoExchange, NoTrackersArt } from "./scenes";

/** What a button on the page opens. The page itself starts nothing: no worker, no request to the server. */
export type StartMode = "setup" | "signin" | "recover";
export type Props = { onStart: (mode: StartMode) => void };

/** The only links that leave this origin. Plain links: nothing is loaded from GitHub (R-SEC-11). */
export const REPO = "https://github.com/hungdohuy/urkey";
/** The published Mac download (docs/operations/release.md). A test keeps its version equal to this app's. */
export const RELEASE = `${REPO}/releases/tag/v${download.version}`;
export const DMG = `${REPO}/releases/download/v${download.version}/${download.file}`;

/** GitHub's own mark, drawn inline so that nothing loads from GitHub. Only for links to the repository. */
export function GitHubMark({ size = 20 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 16 16" fill="currentColor" aria-hidden="true">
      <path d="M8 0c4.42 0 8 3.58 8 8a8.013 8.013 0 0 1-5.45 7.59c-.4.08-.55-.17-.55-.38 0-.27.01-1.13.01-2.2 0-.75-.25-1.23-.54-1.48 1.78-.2 3.65-.88 3.65-3.95 0-.88-.31-1.59-.82-2.15.08-.2.36-1.02-.08-2.12 0 0-.67-.22-2.2.82-.64-.18-1.32-.27-2-.27-.68 0-1.36.09-2 .27-1.53-1.03-2.2-.82-2.2-.82-.44 1.1-.16 1.92-.08 2.12-.51.56-.82 1.28-.82 2.15 0 3.06 1.86 3.75 3.64 3.95-.23.2-.44.55-.51 1.07-.46.21-1.61.55-2.33-.66-.15-.24-.6-.83-1.23-.82-.67.01-.27.38.01.53.34.19.73.9.82 1.13.16.45.68 1.31 2.69.94 0 .67.01 1.3.01 1.49 0 .21-.15.45-.55.38A7.995 7.995 0 0 1 0 8c0-4.42 3.58-8 8-8Z" />
    </svg>
  );
}

/** The installer and the page an AI agent follows (public/). They come from this site, whoever runs it. */
const SITE = window.location.origin;
export const INSTALL_URK = `curl -fsSL ${SITE}/install.sh | sh`;
export const INSTALL_APP = `${INSTALL_URK} -s -- app`;
export const AGENT_GUIDE = `${SITE}/agent-install.md`;

const PHRASES = ["your passwords", "your one-time codes", "your SSH keys", "your notes", "your vault"] as const;
const PHRASE_MS = 1150;

/** Runs through the phrases once and stops: motion ends within 5 s (WCAG 2.2.2) and never starts with reduced motion. */
export function Phrase() {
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

export function Ribbons() {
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

/**
 * Where a vault can live. This must match the code: "This device" is in the Mac app only (ADR 0027 §7),
 * and the synced folder (§3) is not built.
 */
export const HOMES = [
  { kind: "hosted", Icon: Cloud, name: "Hosted by UrKey", status: "By invitation", short: "We run the server", text: "We run the server.", rows: [["You need", "An invitation with a setup code"], ["Works with", "Web, Mac, iPhone, terminal"]] },
  { kind: "cloudflare", Icon: CloudCog, name: "Your Cloudflare account", status: "Available", short: "You run it on your domain", text: "You run it, with the included script.", rows: [["You need", "A Cloudflare account and a domain"], ["Works with", "Web, Mac, iPhone, terminal"]] },
  { kind: "docker", Icon: Container, name: "Docker", status: "Available", short: "You run it on your own machine", text: "You run it, on your own machine.", rows: [["You need", "Docker, and HTTPS to reach it from other devices"], ["Works with", "Web, Mac, iPhone, terminal"]] },
  {
    kind: "device", Icon: HardDrive, name: "This device", status: "Available",
    short: "Mac only: no server, no account", text: "No server and no account. Your Mac has the only copy, so save encrypted copies elsewhere. Sync through iCloud Drive or Dropbox is planned.",
    rows: [["You need", "The Mac app, a free download"], ["Works with", "Mac"]],
  },
] as const;

/** What a server holds and what it never gets (threat model §7). Keep both lists complete and true. */
export const KNOWS = [
  [EyeOff, "The server never gets", [[KeyRound, "Master password, Secret Key, Recovery Key"], [Globe, "Titles, websites, usernames"], [Lock, "Passwords and notes"], [Timer, "Secrets of one-time codes"], [SquareTerminal, "SSH private keys"], [Tag, "Tags, favorites, searches"]]],
  [Eye, "The server can see", [[AtSign, "Your email address"], [Laptop, "Device name, type, app version"], [Hash, "Number of items, rough size"], [Clock, "When you sync"], [RefreshCw, "When you change keys or devices"], [Waypoints, "Your IP address"]]],
] as const;

/** Vault encryption only: never claim it for sign-in, which is not post-quantum (ADR 0029, proposed). */
export const QUANTUM = [
  [<BitKey key="a" count={256} />, "256-bit keys", "Every item has its own random key."],
  [<NoExchange key="b" />, "No key exchange to break", "No public-key encryption protects your vault, so there is none to crack."],
  [<BitKey key="c" count={128} />, "More than a password", "A random 128-bit Secret Key is mixed in on your device."],
] as const;

export const FACTS = [
  [<BitKey key="a" count={128} />, "128-bit", "Secret Key, needed on every new device"],
  [<MemoryArt key="b" />, "64 MiB", "of memory for each guess at your master password"],
  [<ClipboardArt key="c" />, "30 seconds", "until the Mac app clears a password you copied"],
  [<NoTrackersArt key="d" />, "Zero", "trackers, ads and third-party scripts"],
] as const;

export const SAFETY = [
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

/** Everything that is built today, by area. Add a line only when the feature ships. */
export const ALL = [
  [Lock, "Vault", ["Logins, secure notes and SSH keys", "Your own fields, and several websites per login", "Tags, favorites, search and sorting", "Encrypted export and restore"]],
  [KeyRound, "Passwords and codes", ["Random passwords, 8 to 64 characters", "Passphrases, 4 to 10 words", "One-time codes with a countdown", "Hidden until you ask, then hidden again"]],
  [RefreshCw, "Sync and devices", ["Edit offline, sync later", "Both versions kept when edits clash", "See and remove your devices", "Notices about new devices and changed keys"]],
  [ShieldCheck, "Security", ["Zero-knowledge server", "Post-quantum safe vault encryption", "Master password plus Secret Key", "Auto-lock and lock now", "Change your password, Secret Key, Recovery Key or vault key", "With a vault in it, the web app asks before it updates"]],
  [Laptop, "Mac", ["Unlock with Touch ID", "Search and copy from the menu bar", "SSH agent that asks, with apps you approve", "Copied passwords clear after 30 seconds"]],
  [Smartphone, "iPhone", ["Unlock with Face ID or Touch ID", "AutoFill for passwords and codes", "Scan QR codes with the camera", "Copy countdown on the Lock Screen"]],
  [SquareTerminal, "Terminal", ["Find and copy items with urk", "Passwords, codes and public keys", "SSH agent for ssh and git", "Export and restore"]],
  [Server, "Your server", ["Cloudflare or Docker Compose", "No public sign-up, only setup codes", "Stores data it cannot read", "No trackers and no ads"]],
] as const;

export const STEPS = [
  [createArt, "Get a setup code", "The person who runs your server sends you a code."],
  [lockedArt, "Choose a master password", "It never leaves your device, so nobody can reset it for you."],
  [kitArt, "Save your Emergency Kit", "Print it or store it offline. It opens your vault on a new device."],
] as const;

export function ReleaseCard() {
  const release = useRelease();
  return (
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
            {download.file}, {download.megabytes} MB, for macOS 26 or newer. Not notarized by Apple yet, so macOS asks you to allow it. The iPhone app
            is built from source.
          </dd>
        </div>
        <div>
          <dt>SHA-256 of the Mac download</dt>
          <dd>
            <code>{download.sha256}</code>
          </dd>
        </div>
        <div>
          <dt>Install the Mac app from a terminal</dt>
          <dd>
            <code>{INSTALL_APP}</code>
          </dd>
        </div>
        <div>
          <dt>Install urk, the terminal command, on a Mac</dt>
          <dd>
            <code>{INSTALL_URK}</code>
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
  );
}
