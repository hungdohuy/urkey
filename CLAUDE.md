# CLAUDE.md — urkey

urkey is a personal, local-first, end-to-end encrypted password manager: a React + TS PWA,
a Rust core (compiled to WASM for the web), a Rust CLI + SSH agent for macOS, and a
Cloudflare Workers API that stores ciphertext only.

## Current phase: V1.1 — native macOS and iOS apps (owner directive, 2026-11-27)

P2–P7 engineering is complete; their owner-only gates stay in `PROGRESS.md`. V1.1 builds the
native macOS and iOS apps on the shared Rust core (roadmap "V1.1", `docs/requirements/v1.1.md`).
The owner accepted the V1.1 requirements and ADRs 0019–0023 on 2026-11-27, including the crypto
spec amendment for biometric unlock (ADR 0021, container kind 0x08, crypto §8.4).

Implement the specs exactly; any deviation or ambiguity is a spec change recorded in the
relevant change log and flagged in `PROGRESS.md` for the owner. Owner-only steps (code review,
device measurements, Apple signing, deployment credentials, M1/M2) stay listed in `PROGRESS.md`
and are never faked. Real credentials must not be stored until milestone M2 (independent
review, roadmap). The owner updates this section when the phase changes (this text was written
at the owner's request on 2026-11-27).

## Read before working

| Document | Purpose |
|----------|---------|
| `PROGRESS.md` | **Read first.** Current state, next steps, items waiting on the owner, V1 requirement status, session log. |
| `docs/requirements/product-brief.md` | Original brief (do not edit). |
| `docs/requirements/v1.md` | Numbered requirements (R-*), adjustments to the brief, acceptance criteria. Wins over the brief. |
| `docs/requirements/v1.1.md` | V1.1 native-app requirements (R-NAT/MAC/IOS/REL-*), approved 2026-11-27. |
| `docs/architecture/overview.md` | Components, key hierarchy, flows, decisions (D-*). |
| `docs/architecture/data-model.md` | Item plaintext schema, records, D1 tables, local stores. |
| `docs/architecture/sync.md` | Sync protocol, conflicts, idempotency, special situations. |
| `docs/security/` | Threat model, crypto design, recovery, devices. |
| `docs/decisions/` | ADRs. Accepted ADRs are binding. |
| `docs/ux/` | Design principles, design system, screens and components. |
| `docs/roadmap.md` | Phases P0–P7 with acceptance gates; work happens in the current phase only. |

Reference requirement and decision ids (R-SYNC-3, D-2, ...) in code comments, tests and commits
where it helps traceability.

## Workflow for every task

1. Read the relevant docs and existing code before editing.
2. State a short plan: affected files, interfaces, risks.
3. Make one logical change at a time; do not touch unrelated code.
4. Add or update tests with the change.
5. Run format, lint and tests (commands below) and report actual results.
6. Review your own diff for security issues and unnecessary changes.
7. Update docs when behavior or architecture changes; write an ADR for significant decisions.
8. Report what changed, what was tested, and what is still incomplete.
9. Branches (owner decision 2026-12-29): commit on `dev`, never on `main`. Work comes to `main` through a pull request from
   `dev`, merged with a merge commit. Only `scripts/release.sh` raises the version and tags it, on `main`
   (`docs/operations/release.md`). Before pushing `dev`, run `scripts/release/private.sh`.
10. Before ending a session, update `PROGRESS.md`: snapshot, "Resume here", owner items,
   requirement statuses that changed, and one session-log line. Commit it with the work.

If a requirement is ambiguous, state the ambiguity and propose a default.
If a security decision is uncertain, stop and explain the risk instead of guessing.
Never silently change an accepted ADR — propose a superseding one.

## Security rules (non-negotiable)

- Never log, print, panic with, or put in URLs/errors/notifications: master passwords, Secret
  Keys, Recovery Keys, VMKs, DEKs, KEKs, TOTP secrets, SSH private keys, or decrypted item content.
  Secret-holding Rust types must not implement `Debug` or `Display` at all, not even a redacting
  one (owner decision O-2, 2026-11-27), and must use `zeroize`/`ZeroizeOnDrop`. List new secret
  types in the `assert_not_debug!` guard of their crate; it fails the build if one gains `Debug`.
- No custom cryptographic primitives or constructions. Use RustCrypto crates (`argon2`, `hkdf`,
  `chacha20poly1305`, `ed25519-dalek`, `zeroize`) and only as specified in the crypto design.
- All randomness from the OS CSPRNG (`getrandom` / `crypto.getRandomValues`). Never `Math.random`.
- Every persisted or encrypted format has a version and algorithm id. Decoders reject unknown
  versions with a non-secret error.
- Decryption errors are uniform: do not reveal which input (password vs Secret Key, tag vs
  format) was wrong.
- The Worker never receives plaintext vault data or keys and does no vault cryptography;
  it only verifies Ed25519 signatures.
- The WASM API exposes opaque handles, not raw keys (overview §5).
- No placeholder or "TODO: real crypto later" implementations in security-critical paths.
- Never commit credentials, `.dev.vars`, `.env`, real vault data or real keys. Test keys and
  vectors in `tests/fixtures/` are generated, clearly labelled test-only, and never reused.
- No analytics, telemetry or third-party scripts in the web app.
- A green build is not proof of cryptographic correctness; crypto changes need test vectors and
  owner review.

## Repository layout

```text
apps/web/              React + TS PWA (Vite)
apps/apple/            V1.1 native apps (ADR 0020): Swift packages UrkeyCore + UrkeyKit (incl. UrkeyAppModel) and Urkey.xcodeproj (the macOS + iOS app and the UrkeyAutoFill extension, sources in `Urkey/`, `Shared/`, `UrkeyAutoFill/`)
crates/crypto-core/    KDF, AEAD, envelopes — no I/O, no workspace deps
crates/vault-core/     items, TOTP, generator, SSH key parsing
crates/sync-core/      sync state machine (storage/HTTP injected)
crates/client-core/    platform-neutral client session (Core) shared by web and native (ADR 0019)
crates/wasm-bindings/  thin WASM wrapper over client-core for apps/web
crates/apple-ffi/      UniFFI (Swift) wrapper over client-core for the Apple apps (ADR 0019)
crates/cli/            `urk` binary (package `urkey-cli`)
crates/ssh-agent/      agent protocol server
cloud/workers/api/     Cloudflare Worker (cloudflare.config.ts) + D1 migrations; selfhost/ server
deploy/selfhost/       Dockerfile, Caddyfile, TLS override for compose.yaml (self-hosting)
docs/                  requirements, architecture, security, decisions, ux
tests/fixtures/        generated test vectors
tests/integration/     cross-component tests
```

Dependency direction: `crypto-core` ← `vault-core` ← `sync-core` ← {`client-core`, `cli`, `ssh-agent`};
`client-core` ← {`wasm-bindings`, `apple-ffi`} (ADR 0019).

## Toolchain

- Rust stable (pinned in `rust-toolchain.toml`) with `wasm32-unknown-unknown`, rustfmt, clippy.
- `wasm-bindgen` crate pinned to `=0.2.130` to match the installed `wasm-bindgen-cli 0.2.130`;
  bump both together.
- `wasm-pack 0.15.1`. `wasm-opt` is **disabled** for `wasm-bindings` (Cargo.toml metadata):
  binaryen 108 breaks the reference-type tables of wasm-bindgen 0.2.130 in browsers.
- Node 22.23+ (pinned in `.nvmrc`; 24.22+ and 26.12+ also work). The range is in `package.json`
  engines, enforced by `engine-strict`; the `cf` CLI sets the lower bounds. pnpm workspace.
- Cloudflare tooling is the **`cf` CLI** (`cf@1.0.0-rc.6`, a project dev dependency of
  `cloud/workers/api`) with the Vite bundler (`@cloudflare/vite-plugin` 2.0). **Do not use or
  install Wrangler** and do not add a Wrangler config file (ADR 0014). Worker config lives in
  `cloud/workers/api/cloudflare.config.ts`. Telemetry off: `CF_SEND_TELEMETRY=false`.
- Before running an unfamiliar `cf` command: `cf cli search "<task>"`, then `--help`, and
  `--dry-run` where available.
- `cargo-deny` for advisories and licenses.

## Commands

One entry point: **`scripts/dev.sh`** (`setup`, `dev`, `preview`, `test`, `e2e`, `check`, `cli`,
`mac`, `stop`, `doctor`). **`scripts/dev.sh check` on the owner's Mac is the normal gate** before a
commit is reported as tested. CI (`.github/workflows/ci.yml`) runs **only on demand** (owner
decision, 2026-11-27): `gh workflow run ci.yml --ref <branch> [-f jobs=linux|macos]`, a head commit
message containing `[ci]`, or a PR labelled `ci`. Its Linux job runs `scripts/dev.sh check`; the
macOS job builds and tests the CLI, agent and `client-core`. Ask for a CI run when a change touches
Linux-only paths (the file secret store, `wl-copy`/`xclip`) or before a release. The individual
commands below are what the script runs. Keep this list in sync with reality.

```bash
# Rust
cargo fmt --all --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace
cargo deny check
cargo test -p crypto-core --features test-vectors          # crypto vectors (native)
URKEY_WRITE_VECTORS=1 cargo test -p crypto-core --features test-vectors --test vectors  # regenerate: spec change!
wasm-pack test --node crates/crypto-core --features test-vectors --test wasm -- --nocapture
python3 tests/interop/python/verify_crypto_v1.py           # needs tests/interop/python/requirements.txt
cargo test -p crypto-core --release --test bench_argon2 -- --ignored --nocapture
(cd crates/crypto-core && cargo +nightly fuzz run open_container -- -max_total_time=60)

# WASM (output is git-ignored)
pnpm wasm                    # = wasm-pack build crates/wasm-bindings --target web --release --out-dir ../../apps/web/src/wasm

# Web + Worker (from repo root)
pnpm install
pnpm -r lint
pnpm -r typecheck
pnpm -r test
pnpm --filter web build
pnpm audit --prod
pnpm --filter api dev            # cf dev on :8787, local D1; GET /v1/health
pnpm --filter api build          # cf build
pnpm --filter api migrate:local  # cf d1 migrations apply <local id> --local
cargo run -p urkey-cli -- --version   # the `urk` binary

# Apple (macOS only, full Xcode; ADR 0019/0020)
scripts/dev.sh mac [--demo] [--fresh] [--no-build] [--no-server]  # API + build + open "UrKey Dev" for hand testing (own data, never the real vault); --no-server opens the app only; --demo opens it signed in and unlocked with the fake demo account (seeds one if needed, uses a running API)
scripts/dev.sh api [--fresh]       # the local API only (:8787), e.g. for the iOS simulator app
scripts/dev.sh seed                # FAKE demo account (33 items, 5 vaults, one-time codes, icons, devices, events) in the API running on :8787; details in target/test-account.txt (git-ignored)
scripts/apple.sh seed [--debug]    # same, starting its own throwaway Worker; URKEY_SEED_API=<origin> uses a running API instead
scripts/apple.sh build [--debug]   # Rust core -> UrkeyFFI.xcframework + Swift bindings (git-ignored)
scripts/apple.sh test [--debug]    # build, lint, then Swift package tests (UrkeyCore, UrkeyKit incl. UrkeyAppModel) on macOS + an iOS simulator
scripts/apple.sh lint              # no print/dump/NSLog in Swift Sources
scripts/apple.sh demo-test         # the automatic sign-in of `dev.sh mac --demo` (URKEY_DEV_APP, only in UrKey Dev) against the API and seeded account
scripts/apple.sh e2e               # UrkeyKit vs a real local Worker (needs the Node version of .nvmrc on PATH)
scripts/apple.sh app               # build "UrKey Dev" for hand testing: own bundle id and data, always ad-hoc signed, local API, no Touch ID
scripts/apple.sh app --touch-id    # the app for the owner's own use, Touch ID unlock (Apple team in Local.xcconfig); or --no-touch-id, like the public download, from HEAD (docs/operations/alpha.md)
scripts/apple.sh dmg               # public download: target/release-mac/UrKey-<version>.dmg + SHA256SUMS from committed code (docs/operations/release.md)
scripts/release.sh <version> [--rehearse]  # whole release, on main after the pull request from dev is merged: version, builds, checks, summary, then publishes after a typed "yes". LIVE: the owner runs it; use --rehearse unless asked to publish
scripts/release/private.sh         # before pushing dev: no server address, team id or email in what is about to be public
scripts/release/cli.sh             # public download of `urk` from the release tag -> target/release-cli/, checksum into apps/web/public/install.sh (publishes nothing)
tests/integration/install_sh.sh    # /install.sh of the web app (Mac app and urk) against a made-up release; also in `dev.sh check`
tests/integration/release_sh.sh    # scripts/release.sh against a made-up repository, GitHub and website; also in `dev.sh check` on a Mac
scripts/apple.sh uitest            # app-hosted + UI tests (~10 min; unlocked screen, hands off mouse and keyboard); needs macOS Developer Mode (`sudo DevToolsSecurity -enable`)
scripts/apple.sh ios [--debug]    # build the iOS app + AutoFill extension for a simulator and run the app-hosted tests there
scripts/apple.sh uitest --ios      # the 3 iOS UI tests on an iPhone simulator (~2.5 min), against a local Worker; no screenshots
scripts/apple.sh shots [mac|ios|all]  # light+dark UI screenshots in target/ui-shots/{mac,ios}/: macOS offscreen render of our own views, iOS simulator screen; test data only (see UI verification)
node scripts/brand/dmg-background.mjs # scripts/release/dmg/background.svg -> the background of the DMG window (docs/operations/release.md)
node scripts/brand/vector-art.mjs     # docs/ux/assets/vector/*.svg -> app Illustration* sets + landing page WebP (brand.md §5.2)
node scripts/brand/lucide-icons.mjs   # Lucide icons of the pinned lucide-react -> symbol images of the Apple apps + licence copies (docs/ux/ui-language.md); after a Lucide upgrade

# Cloudflare deployment (owner only; settings in the git-ignored deploy.env, docs/operations/deploy.md)
scripts/deploy.sh check                      # dry run of both Workers with the real settings; changes nothing
scripts/deploy.sh migrate|api|app            # LIVE: only when the owner asks for it in the current task
scripts/deploy.sh admin user add <email>     # LIVE: invite a user, prints a one-time setup code

# Self-hosting (ADR 0018, docs/operations/selfhost.md)
docker compose up -d --build                 # Caddy on :8080 (app) / :8787 (API), API in workerd, D1 in a volume
docker compose exec api urkey-admin user add <email>   # no sign-up (ADR 0027 §4): prints a one-time setup code; also list/reissue/cancel
URKEY_E2E_APP_URL=http://localhost:8080 pnpm --filter web exec playwright test --trace off   # e2e against it (since ADR 0027 §4 the self-hosted server has no sign-up, so tests that create accounts fail there)

# End to end (need OpenSSH client + server; Playwright uses the preinstalled Chromium)
tests/integration/cli_e2e.sh                 # cf dev + two urk devices + agent + sshd + export/restore
pnpm --filter web e2e                        # Playwright: dev server + production build (CSP, SW, offline)
# Each run creates accounts; account creation is rate-limited (10/hour/IP), so with a reused
# local API restart it (`pnpm --filter api e2e:server` wipes local state) between many runs.
```

Never run `cf deploy` (other than `cf deploy --dry-run`), `cf auth login`, or remote D1/R2
commands (anything without `--local`) unless the owner asks for it in the
current task.

## Conventions

- Rust: edition 2024, `#![forbid(unsafe_code)]` in `crypto-core`, `vault-core`, `sync-core`
  (any exception needs an ADR). Errors via `thiserror`; no `unwrap()` outside tests.
- TypeScript: `strict: true`, no `any` in exported APIs, validate all API input at the Worker
  boundary.
- API and storage schemas are defined once and checked by shared JSON fixtures on both the
  Rust and TS side.
- ADRs: `docs/decisions/NNNN-short-title.md` with Status / Context / Decision / Consequences.
- Lint rules enforce some security rules: no `console`, no `Math.random`, no
  `dangerouslySetInnerHTML`, Rust `unwrap/expect/panic/print` denied outside tests.
- Exact versions everywhere (`save-exact`, pinned toolchain, `wasm-bindgen = "=0.2.130"`).
- Commits: imperative subject, body explains why; reference R-/D- ids where relevant.
- Product name in UI: every user-visible text writes it **"UrKey"** (capital U and K) — titles,
  headings, messages, notifications, exported file text, bundle display name, web `<title>`.
  Code, identifiers, package/binary/file names, storage keys and event names keep `urkey`/`Urkey`/`urk`.
- Brand and visual design: follow `docs/ux/brand.md` (logo, icons, palette, gradient) and
  `docs/ux/design-principles.md`; colours come from the tokens (web `tokens.css`, macOS `Theme.swift`).
- UI verification: you may take screenshots of the app so the owner can review the look without opening it, but
  only the safe kinds: iOS simulator screenshots and the offscreen render of the app's own views (macOS), with test
  data only, written to `target/ui-shots/` (git-ignored). Never capture the Mac desktop or a window (`screencapture`,
  `XCUIElement.screenshot()` on macOS) and never record video: a window capture once caught another app's content.
  Design work follows Apple's HIG (iOS 26 / macOS 26 Liquid Glass; reference copy of the owner's chosen
  `dickwu/apple-design-skill` guidance, MIT, in the notes of `docs/ux/native-ui-refresh.md`).
- Icons, button words and dialogs: follow `docs/ux/ui-language.md`. Icons are Lucide, chosen by meaning from `apps/web/src/ui/icons.ts` (web)
  and `apps/apple/Shared/AppIcon.swift` (Apple apps), so the same action has the same icon and the same words everywhere.
- Logo use: the shield mark is for the app icon, Dock and About only. Screens show illustrations (`Illustration`), never the mark. A screen with no fitting illustration is listed for the owner, who adds the art.
- UI: original design system (no third-party product assets, names or copy); sensitive values masked by
  default; every action has visible feedback; keyboard accessible.
