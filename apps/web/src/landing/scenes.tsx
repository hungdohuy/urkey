/**
 * The moving pictures of the landing page (ux/screens.md §3.1). Plain HTML, SVG and CSS keyframes: no library, no
 * request. Rules: a scene moves only while it is on screen (`data-live`), stops with the page's pause button, and its
 * resting styles are the finished picture, which is what reduced motion shows. Sample data only.
 */
import {
  Check, Copy, Eye, Files, Globe, KeyRound, Laptop, Lock, MousePointer2, Network, Search, Smartphone, SquareTerminal, Star, Unplug, type LucideIcon,
} from "lucide-react";
import { useEffect, useRef, useState, type ReactNode } from "react";
import { TypeTile } from "../ui/kit";
import lockedArt from "./img/locked.webp";
import c from "./scenes.module.css";

/** One picture for assistive technology (`label`), or decoration beside text that says the same (no label). */
export function Scene({ label, className = "", children }: { label?: string; className?: string | undefined; children: ReactNode }) {
  const ref = useRef<HTMLDivElement>(null);
  const [live, setLive] = useState(false);
  useEffect(() => {
    if (ref.current === null || typeof IntersectionObserver !== "function") return;
    const seen = new IntersectionObserver((entries) => setLive(entries.some((e) => e.isIntersecting)), { rootMargin: "-8% 0px" });
    seen.observe(ref.current);
    return () => seen.disconnect();
  }, []);
  return (
    <div ref={ref} className={`${c.scene} ${className}`} data-live={live || undefined} {...(label === undefined ? { "aria-hidden": true } : { role: "img", "aria-label": label })}>
      {children}
    </div>
  );
}

/* ---- Zero knowledge: one item from the Mac, through the server, to the iPhone ---- */

/** Sample text, not real ciphertext. */
const HEX = [
  "9f 3c a1 7e 04 d8 5b 62", "e7 19 c0 4a 8d f6 23 b5", "71 0e dc 98 46 aa 1f 53", "c7 e2 08 b9 64 3d f1 87",
  "2a 95 5e c4 d0 7b 16 ea", "39 82 6f 0c b3 58 e5 9a", "21 74 cd 4f 90 6b ae 13", "d5 48 fc 27 81 3e b0 69",
] as const;

function Wire({ bytes }: { bytes: readonly string[] }) {
  return (
    <div className={c.wire}>
      {bytes.map((b) => (
        <span key={b} className={c.packet}>
          {b}
        </span>
      ))}
    </div>
  );
}

function OpenItem({ place, Icon }: { place: string; Icon: LucideIcon }) {
  return (
    <div className={c.device}>
      <span className={c.place}>
        <Icon size={18} /> {place}
      </span>
      <div className={c.item}>
        <TypeTile type="login" title="Example Bank" />
        <span>
          <strong>Example Bank</strong>
          <span className={c.dim}>alice@example.test</span>
        </span>
      </div>
      <div className={c.keys}>
        <span>
          <KeyRound size={14} /> Password
        </span>
        <b>+</b>
        <span>
          <KeyRound size={14} /> Secret Key
        </span>
      </div>
      <span className={c.lockBadge}>
        <Lock size={18} />
      </span>
    </div>
  );
}

export function Journey() {
  return (
    <Scene className={c.journey} label="A login is readable on your Mac, crosses the server as unreadable bytes, and is readable again on your iPhone. The master password and Secret Key stay on the two devices.">
      <OpenItem place="Your Mac" Icon={Laptop} />
      <Wire bytes={["9f", "3c", "a1"]} />
      <div className={c.server}>
        <span className={c.place}>
          <Eye size={18} /> All the server sees
        </span>
        {[0, 1, 2].map((r) => (
          <div key={r} className={c.rack}>
            <i />
            <div className={c.hex}>
              <div>
                {[...HEX.slice(r * 2), ...HEX.slice(0, r * 2), ...HEX.slice(r * 2, r * 2 + 1)].map((h, i) => (
                  <code key={i}>{h}</code>
                ))}
              </div>
            </div>
          </div>
        ))}
      </div>
      <Wire bytes={["7e", "04", "d8"]} />
      <OpenItem place="Your iPhone" Icon={Smartphone} />
    </Scene>
  );
}

/* ---- Harvest now, decrypt later: three frames ---- */

function Recorder() {
  const reel = (x: number) => (
    <g className={c.reel}>
      <circle cx={x} cy="116" r="34" className={c.night2} />
      <path d={`M${String(x)} 88V104M${String(x)} 128V144M${String(x - 28)} 116H${String(x - 12)}M${String(x + 12)} 116H${String(x + 28)}`} className={c.lineCyan} />
      <circle cx={x} cy="116" r="8" className={c.fillCyan} />
    </g>
  );
  return (
    <svg viewBox="0 0 320 200">
      <path d="M0 30H320" className={c.cable} />
      <path d="M0 30H320" pathLength="100" className={c.stream} />
      <path d="M160 30V56" className={c.cable} />
      <rect x="50" y="56" width="220" height="124" rx="20" className={c.night1} />
      {reel(112)}
      {reel(208)}
      <path d="M112 150H208" className={c.lineSoft} />
      <circle cx="74" cy="78" r="6" className={c.rec} />
    </svg>
  );
}

function QuantumComputer() {
  return (
    <svg viewBox="0 0 320 200">
      <g className={c.lineSoft}>
        <path d="M104 26V74M216 26V74M122 82V122M198 82V122M140 130V160M180 130V160" />
      </g>
      <ellipse cx="160" cy="24" rx="78" ry="13" className={c.plate} />
      <ellipse cx="160" cy="78" rx="60" ry="11" className={c.plate} />
      <ellipse cx="160" cy="126" rx="42" ry="9" className={c.plate} />
      <rect x="138" y="152" width="44" height="34" rx="8" className={c.chip} />
      <g className={c.orbits}>
        <ellipse cx="160" cy="100" rx="136" ry="44" pathLength="100" className={c.orbit} />
        <ellipse cx="160" cy="100" rx="136" ry="44" pathLength="100" className={c.electron} />
        <ellipse cx="160" cy="100" rx="136" ry="44" pathLength="100" className={`${c.orbit} ${c.tilt}`} />
        <ellipse cx="160" cy="100" rx="136" ry="44" pathLength="100" className={`${c.electron} ${c.tilt} ${c.late}`} />
      </g>
    </svg>
  );
}

function StillLocked() {
  return (
    <svg viewBox="0 0 320 200">
      <g className={c.beams}>
        <path d="M0 60L92 84L36 24" pathLength="100" />
        <path d="M0 118H88L30 158" pathLength="100" />
        <path d="M0 176L96 146L60 196" pathLength="100" />
      </g>
      <circle cx="196" cy="112" r="84" className={c.shieldRing} />
      <circle cx="196" cy="112" r="84" className={c.shieldDots} />
      <path d="M170 104V82a26 26 0 0 1 52 0V104" className={c.shackle} />
      <rect x="152" y="100" width="88" height="66" rx="16" className={c.lockBody} />
      <path d="M196 124a9 9 0 0 1 5 16.500V150h-10v-9.500a9 9 0 0 1 5-16.500Z" className={c.keyhole} />
    </svg>
  );
}

const FRAMES = [
  ["Today", "Someone records your encrypted data", <Recorder key="r" />],
  ["Years later", "A quantum computer attacks the copy", <QuantumComputer key="q" />],
  ["Your vault", "Stays shut: no known quantum attack opens it", <StillLocked key="l" />],
] as const;

/** One of the three frames, for a phone's row of cards. The text beside the picture says it all. */
export function HarvestFrame({ at }: { at: number }) {
  const frame = FRAMES[at];
  return frame === undefined ? null : (
    <div className={c.frame}>
      <Scene>{frame[2]}</Scene>
      <strong>{frame[0]}</strong>
      <span>{frame[1]}</span>
    </div>
  );
}

export function Harvest() {
  return (
    <Scene className={c.frames} label="Three steps. Today someone records your encrypted data. Years later a quantum computer attacks the copy. Your vault stays shut, because no known quantum attack opens it.">
      {FRAMES.map(([when, text, art]) => (
        <div key={when} className={c.frame}>
          {art}
          <strong>{when}</strong>
          <span>{text}</span>
        </div>
      ))}
    </Scene>
  );
}

/** One dot for each bit of a key. Which dots are lit is a fixed pattern, not a key. */
function Bits({ count }: { count: 128 | 256 }) {
  return (
    <svg viewBox={`0 0 320 ${String(count / 1.6)}`} className={c.bits}>
      {Array.from({ length: count }, (_, i) => (
        <circle key={i} cx={(i % 32) * 10 + 5} cy={Math.floor(i / 32) * 20 + 10} r="3.6" className={(i * 7 + (i >> 3) * 5) % 11 < 5 ? c.bitOn : c.bit} />
      ))}
    </svg>
  );
}

export function BitKey({ count }: { count: 128 | 256 }) {
  return (
    <Scene className={c.bitScene}>
      <Bits count={count} />
    </Scene>
  );
}

export function NoExchange() {
  return (
    <Scene className={c.noExchange}>
      <Laptop size={44} strokeWidth={1.5} />
      <span>
        <Unplug size={26} />
      </span>
      <Network size={44} strokeWidth={1.5} />
    </Scene>
  );
}

/* ---- The vault: pick, copy, done ---- */

const ROWS = [
  ["login", "Example Bank", "alice"],
  ["login", "Mail", "alice@example.test"],
  ["ssh_key", "Build server", "ssh-ed25519"],
  ["note", "Wi-Fi at home", "Secure note"],
] as const;

export function VaultScene() {
  return (
    <Scene className={c.vault} label="The vault: a list of logins, SSH keys and notes beside an open login. A pointer copies the hidden password with one click.">
      <div className={c.vaultList}>
        <span className={c.searchField}>
          <Search size={16} /> Search
        </span>
        {ROWS.map(([type, title, sub]) => (
          <div key={title} className={`${c.item} ${title === "Mail" ? c.itemOn : ""}`}>
            <TypeTile type={type} title={title} />
            <span>
              <strong>{title}</strong>
              <span className={c.dim}>{sub}</span>
            </span>
          </div>
        ))}
      </div>
      <div className={c.vaultDetail}>
        <strong className={c.vaultTitle}>
          Mail <Star size={18} />
        </strong>
        <span className={c.field}>
          <span className={c.dim}>Username</span>
          <span>alice@example.test</span>
        </span>
        <span className={c.field}>
          <span className={c.dim}>Password</span>
          <span className={c.mono}>••••••••••••</span>
          <span className={c.copy}>
            <Copy size={18} />
          </span>
        </span>
        <span className={c.field}>
          <span className={c.dim}>One-time code</span>
          <span className={c.mono}>492 039</span>
        </span>
        <span className={c.toast}>
          <Check size={16} /> Password copied
        </span>
      </div>
      <MousePointer2 className={c.pointer} size={26} />
    </Scene>
  );
}

/** Sample characters that roll into place. Not a password anyone uses, and not how the generator picks (that is the OS random source). */
const REELS = ["k7Qm", "x2Vd", "R9#t", "4bHz", "wN3+", "T8ye", "%c6J", "p5Lg", "a!K1", "Z3fr", "6Yq?", "nD0w", "u&4B", "E7sj"] as const;

export function GeneratorScene() {
  return (
    <Scene className={c.generator} label="Random characters roll into place and form a strong password.">
      <div className={c.reels}>
        {REELS.map((r, i) => (
          <span key={i}>
            <span>
              {Array.from(r + r.charAt(0)).map((ch, k) => (
                <i key={k}>{ch}</i>
              ))}
            </span>
          </span>
        ))}
      </div>
      <div className={c.strength}>
        <i />
      </div>
      <span className={c.dim}>Excellent</span>
    </Scene>
  );
}

/* ---- One-time codes ---- */

/** Looks like a QR code and holds nothing: only the three corner marks and a fixed pattern. */
function Qr() {
  const cells: ReactNode[] = [];
  const corner = (x: number, y: number) => (x < 7 && y < 7) || (x > 13 && y < 7) || (x < 7 && y > 13);
  for (let y = 0; y < 21; y++) for (let x = 0; x < 21; x++) if (!corner(x, y) && (x * x * 3 + y * 5 + x * y * 7) % 5 < 2) cells.push(<rect key={`${String(x)}-${String(y)}`} x={x} y={y} width="1" height="1" />);
  return (
    <svg viewBox="-1 -1 23 23" shapeRendering="crispEdges">
      {cells}
      {([[0, 0], [14, 0], [0, 14]] as const).map(([x, y]) => (
        <path key={`${String(x)}-${String(y)}`} fillRule="evenodd" d={`M${String(x)} ${String(y)}h7v7h-7zM${String(x + 1)} ${String(y + 1)}v5h5v-5zM${String(x + 2)} ${String(y + 2)}h3v3h-3z`} />
      ))}
    </svg>
  );
}

const CODES = [
  ["Example Bank", "318 204", "640 917"],
  ["Mail", "492 039", "058 326"],
  ["Code hosting", "770 156", "213 885"],
] as const;

/** The rings take 30 real seconds, like the codes. */
export function CodesScene() {
  return (
    <Scene className={c.codes} label="A QR code is scanned. Three logins show their six-digit codes, each with a ring that counts down 30 seconds before the next code.">
      <div className={c.qr}>
        <Qr />
        <i />
      </div>
      <div className={c.codeList}>
        {CODES.map(([title, now, next]) => (
          <div key={title} className={c.codeRow}>
            <TypeTile type="login" title={title} />
            <strong>{title}</strong>
            <span className={c.code}>
              <span>
                <i>{now}</i>
                <i>{next}</i>
              </span>
            </span>
            <svg viewBox="0 0 36 36" width="28" height="28">
              <circle cx="18" cy="18" r="15" className={c.ringBack} />
              <circle cx="18" cy="18" r="15" className={c.ring} pathLength="30" />
            </svg>
          </div>
        ))}
      </div>
    </Scene>
  );
}

/* ---- Apps: one vault in the middle ---- */

const NODES = [
  [Globe, "Web app"],
  [Laptop, "Mac app"],
  [Smartphone, "iPhone app"],
  [SquareTerminal, "Command line"],
] as const;

export function Hub() {
  const paths = ["M250 200L90 76", "M250 200L410 76", "M250 200L90 324", "M250 200L410 324"];
  return (
    <Scene className={c.hub} label="One vault in the middle, in sync with the web app, the Mac app, the iPhone app and the command line.">
      <svg viewBox="0 0 500 400">
        <circle cx="250" cy="200" r="150" className={c.hubRing} />
        <circle cx="250" cy="200" r="110" className={c.hubRing} />
        {paths.map((d, i) => (
          <g key={d}>
            <path d={d} className={c.spoke} />
            <path d={d} pathLength="100" className={`${c.pulse} ${i % 2 === 1 ? c.pulseBack : ""}`} />
          </g>
        ))}
      </svg>
      <img src={lockedArt} width={480} height={480} alt="" loading="lazy" />
      {NODES.map(([Icon, label]) => (
        <span key={label} className={c.node}>
          <Icon size={34} strokeWidth={1.6} />
          {label}
        </span>
      ))}
    </Scene>
  );
}

/* ---- Where the vault lives: one small map for each place ---- */

export type HomeKind = "hosted" | "cloudflare" | "docker" | "device";

export function HomeMap({ kind }: { kind: HomeKind }) {
  const laptop = (x: number, y: number) => (
    <g className={c.mapDevice}>
      <rect x={x} y={y} width="54" height="36" rx="5" />
      <path d={`M${String(x - 8)} ${String(y + 42)}H${String(x + 62)}`} />
    </g>
  );
  const phone = (x: number, y: number) => <rect x={x} y={y} width="24" height="42" rx="6" className={c.mapDevice} />;
  const cloud = <path d="M172 84a22 22 0 0 1 3-43a32 32 0 0 1 60-6a25 25 0 0 1 8 49Z" className={c.mapHome} />;
  const lock = (x: number, y: number) => (
    <g className={c.mapLock}>
      <path d={`M${String(x - 6)} ${String(y - 2)}v-5a6 6 0 0 1 12 0v5`} />
      <rect x={x - 9} y={y - 3} width="18" height="14" rx="4" />
    </g>
  );
  if (kind === "device")
    return (
      <Scene className={c.map}>
        <svg viewBox="0 0 268 130">
          <g className={c.mapHome}>
            <rect x="34" y="22" width="106" height="68" rx="9" />
            <path d="M20 100H154" />
          </g>
          {lock(87, 56)}
          <path d="M160 62H200" className={c.mapWire} />
          <path d="M160 62H200" pathLength="100" className={c.mapFlow} />
          <g className={c.mapDevice}>
            <rect x="206" y="40" width="40" height="44" rx="7" />
            <path d="M215 72H237M215 52H228" />
          </g>
        </svg>
      </Scene>
    );
  return (
    <Scene className={c.map}>
      <svg viewBox="0 0 268 130">
        {laptop(16, 14)}
        {phone(30, 78)}
        <path d="M84 34C120 34 124 62 160 62" className={c.mapWire} />
        <path d="M66 98C116 98 124 70 160 70" className={c.mapWire} />
        <path d="M84 34C120 34 124 62 160 62" pathLength="100" className={c.mapFlow} />
        <path d="M66 98C116 98 124 70 160 70" pathLength="100" className={`${c.mapFlow} ${c.mapFlowBack}`} />
        {kind === "docker" ? (
          <>
            <path d="M160 60L208 22L256 60" className={c.mapRoof} />
            <rect x="172" y="56" width="72" height="54" rx="6" className={c.mapHome} />
            <path d="M190 56V110M208 56V110M226 56V110" className={c.mapSlats} />
          </>
        ) : (
          cloud
        )}
        {kind === "docker" ? lock(208, 82) : lock(208, 58)}
        {kind === "cloudflare" && (
          <g className={c.mapYou}>
            <circle cx="208" cy="103" r="6" />
            <path d="M196 122a12 10 0 0 1 24 0" />
          </g>
        )}
      </svg>
    </Scene>
  );
}

/* ---- SSH: the agent asks, then signs ---- */

export function SshScene() {
  return (
    <Scene className={c.ssh} label="You type git push in the terminal. UrKey asks: Allow SSH signing? You click Allow, and the push goes through.">
      <div className={c.terminal}>
        <span className={c.bar}>
          <i />
          <i />
          <i />
        </span>
        <code>
          <b>$</b> <span className={c.typed}>git push</span>
        </code>
        <code className={c.out1}>To git.example.test:alice/site.git</code>
        <code className={c.out2}>
          <Check size={15} /> main → main
        </code>
      </div>
      <div className={c.prompt}>
        <span className={c.promptHead}>
          <KeyRound size={26} />
          <span>
            <strong>Allow SSH signing?</strong>
            <span className={c.dim}>Build server, from Terminal</span>
          </span>
        </span>
        <span className={c.promptButtons}>
          <span>Deny</span>
          <span className={c.allow}>Allow</span>
        </span>
        <MousePointer2 className={c.sshPointer} size={24} />
      </div>
    </Scene>
  );
}

/* ---- How the key is made (crypto design §4.1, §7) ---- */

export function KeyRecipe() {
  return (
    <Scene className={c.recipe} label="Your master password goes through Argon2id. The result and your Secret Key are combined with HKDF into the key that unlocks your vault, which is encrypted with XChaCha20-Poly1305.">
      <div className={c.recipeIn}>
        <span className={c.ingredient}>
          <span className={c.mono}>••••••••</span> Master password
        </span>
        <i className={c.arrow} />
        <span className={c.machine}>Argon2id</span>
      </div>
      <div className={c.recipeIn}>
        <span className={c.ingredient}>
          <KeyRound size={18} /> Secret Key
        </span>
      </div>
      <i className={c.arrow} />
      <span className={c.machine}>HKDF</span>
      <i className={c.arrow} />
      <span className={c.outcome}>
        <Lock size={26} /> <strong>Your vault</strong> XChaCha20-Poly1305
      </span>
    </Scene>
  );
}

export function MemoryArt() {
  return (
    <Scene className={c.memory}>
      {Array.from({ length: 64 }, (_, i) => (
        <i key={i} />
      ))}
    </Scene>
  );
}

export function ClipboardArt() {
  return (
    <Scene className={c.clipboard}>
      <svg viewBox="0 0 100 100">
        <circle cx="50" cy="50" r="42" className={c.ringBack} />
        <circle cx="50" cy="50" r="42" className={c.ring} pathLength="30" />
      </svg>
      <Files size={30} />
    </Scene>
  );
}

export function NoTrackersArt() {
  return (
    <Scene className={c.radar}>
      <i />
      <i />
      <i />
      <b>0</b>
    </Scene>
  );
}
