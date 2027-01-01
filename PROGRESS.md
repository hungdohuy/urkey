# Progress

The single place to see where urkey stands and pick up where the last session stopped.
**Read this first; update it at the end of every working session** (see `CLAUDE.md`).

Legend: ✅ done · 🟡 partly done / in progress · ⬜ not started · ⏸ waiting on the owner

## Snapshot

| | |
|--|--|
| Last updated | 2027-01-01 |
| Current phase | **V1.1 — native macOS and iOS apps (N0–N5 built; N6 release is the owner's)** (owner directive 2026-11-27, `CLAUDE.md`). N0 (design) ✅: requirements, ADRs 0019–0023 and the crypto spec amendment (kind 0x08) approved by the owner on 2026-11-27. N1 part 1 (`client-core`) done and verified on the Mac, including all 15 Playwright tests. P2–P7 owner gates still open (below). |
| Branch | Work on `dev`, pull request to `main`, release and tag on `main` (`docs/operations/release.md`, owner decision 2026-12-29). `main` (created 2026-12-25 from `claude/youthful-archimedes-v6dhz1`, same history) |
| CI | **On demand only** (since 2026-11-27): `gh workflow run ci.yml --ref <branch>`, `[ci]` in the head commit message, or a PR labelled `ci`. The local gate is `scripts/dev.sh check` on the Mac. Last CI run: [run 30](https://github.com/hungdohuy/urkey/actions/runs/45969566215) on `87269ab`, both green. |
| Run it | `scripts/dev.sh dev` (local), or `docker compose up -d --build` (self-hosted, ADR 0018). |
| V1 requirements | 47 of 48 done, 1 partly done (R-SSH-2 needs the launchd check on a Mac); R-SSH-5 done in code (V1.1 N3), its real-`ssh` manual rows are the owner's |
| V1.1 requirements | `docs/requirements/v1.1.md` (approved 2026-11-27); N2 (macOS app) done, see the table below |
| Version | `0.1.6` (alpha): CLI, web and Apple apps; the published Mac app is `v0.1.6` |
| Data | **Test data only** until M2. Deployed to the owner's Cloudflare account since 2026-12-25 (`docs/operations/deploy.md`). |

## Resume here (next steps, in order)

**Alpha (0.1.0), 2026-12-25:** ready to use with test data; `docs/operations/alpha.md` is the checklist. The server is live on
Cloudflare (O-8) and the signed Mac build points to it (O-18). Left for the owner: invite yourself, then the manual checks (M1).
Accept or change ADR 0028 (O-29). Engineering, when the owner wants it: bring back the
Mac editor's icon control (`IconEditorHeader`; the comment in `ItemEditorView.swift` says how).

**One UI language, 2026-12-28** (owner request, `docs/ux/ui-language.md`): Lucide icons, the same words and one dialog pattern on web,
Mac and iPhone/iPad; not in a release yet. Left: the owner's look on a real iPhone (O-31), complete iPhone screenshots
(`scripts/apple.sh shots ios`: 31 light ones exist, the run was stopped before the dark ones), the iPhone UI tests (`scripts/apple.sh uitest --ios`)
with the new labels.

**New look for web, Mac and iPhone, 2026-12-29** (owner request with a sample of cards and motion, `docs/ux/design-principles.md` §3.2, §3.8):
borderless cards, a highlight that slides, codes that roll, a check on Copy, coloured digits and symbols in passwords, and a bar at the
bottom of the web app on phones (Settings, the generator and Lock could not be reached there before). Not in a release yet. Left: the
owner's look (O-34), VoiceOver on a real iPhone for the menus (session log, 2026-12-30 (a)). The Mac got a
second, bolder pass on 2026-12-30 (session log (b)), and the web and the iPhone now have it too (the newest 2026-12-30 entry). Then: `scripts/apple.sh uitest`.

**SSH: unlock on request and one dialog, 2026-12-29** (owner request, ADR 0030 accepted): built and tested, not in a release yet. Left:
a try with a real finger (O-32).

**V1.1, native apps** (roadmap "V1.1", stages N0–N6; N0 and N1 done):
1. **N1 ✅** (2026-11-27): `Core` lives in `crates/client-core`; `wasm-bindings` and the new
   `crates/apple-ffi` (UniFFI) are thin wrappers. `scripts/apple.sh` builds the xcframework;
   `apps/apple/UrkeyCore` has 4 Swift tests passing on macOS and the iOS simulator. Full
   `scripts/dev.sh check` is green on the Mac (incl. 15 Playwright tests).
2. **N2 — macOS app ✅** (2026-11-27, `docs/architecture/native-apps.md`): `scripts/apple.sh app` builds it,
   `scripts/apple.sh uitest` runs 4 UI tests against a local Worker. Run it yourself: `scripts/dev.sh dev`, then open
   `target/apple/DerivedData-Dev/Build/Products/Debug/Urkey.app` (test data only). Do the Mac checks of
   `docs/operations/manual-test.md` §7. **N3 (SSH confirmation, ADR 0023) ✅ 2026-11-28**
   (`docs/architecture/ssh-confirm.md`; owner: the real-`ssh` rows of manual §7). **N4 (iOS app + AutoFill, ADR 0022) ✅ 2026-11-28, tasks N4.1–N4.7**: design
   `docs/architecture/ios-app.md` written 2026-11-28, tasks N4.1–N4.7, **built on its proposed defaults (Q-N4-1…8) because the
   owner said "continue follow the plan"; please review them, esp. Q-N4-3 (no export on iOS) and the R-IOS-4 clarification (the
   app, not the extension, writes the Quick fill identities)**; **N5 (biometric unlock, ADR 0021 + 0024) ✅ built 2026-11-28, tasks N5.1–N5.9** (`docs/architecture/biometric-unlock.md`); **Next:** N6 (release: Apple account, signing, TestFlight: owner). Not done in N2: UI tests for TOTP / SSH import / Settings /
   export, undo for delete.
   **Menu bar extra ✅ built 2026-11-28** (`docs/ux/menu-bar-quick-access.md`); owner: manual §7 "Menu bar" rows.
   **Illustrations ✅ built 2026-11-28** (`docs/ux/brand.md` §5, `scripts/brand/illustrations.sh`): the owner's illustration sheet is cut into transparent image sets and shown on the empty vault, no-results, welcome and sign-in screens; Locked/Generate/Import art is in the catalog but not wired. Owner: check the look.
3. **Brand ✅** (2026-11-28, `docs/ux/brand.md`): the owner's UrKey logo, icons and palette are applied to the web
   app and the macOS app; user-visible text says "UrKey" (rule in `CLAUDE.md`). Owner: check the look (O-21).
5. **Owner, later:** Apple Developer team id for App Groups / Keychain sharing / AutoFill (O-18).
   Optional: `pip install -r tests/interop/python/requirements.txt` so `check` runs the Python vector check.
   Rules that carry over: no secrets in logs, no `Debug` on secret types (`assert_not_debug!`),
   test data only until M2, nothing deployed without the owner.

**Still open from P2–P7:**

1. **Owner:** review and decide the items in [Waiting on the owner](#waiting-on-the-owner),
   starting with the code review (O-3).
2. **Owner:** run the manual checklist `docs/operations/manual-test.md` with
   `./scripts/dev.sh dev` (section 5 on the Mac closes O-6; the phone-width check closes O-12).
   `setup` and `dev` were confirmed working on the owner's machine on 2026-11-27.
3. **Owner:** deployment (O-8) following `docs/operations/deploy.md`, then M1 (two weeks with
   test data on two devices plus the CLI).
4. **Engineering, optional before the review:**
   - a parallel-push stress test against deployed D1 (P4);
   - R2 snapshots, once Q-5 is decided (O-5).
5. On each session: run `scripts/dev.sh check` and keep this file current.

## Waiting on the owner

| # | What | Why it matters | Where |
|---|------|----------------|-------|
| O-3 | Review the code (P1 crypto core first, then vault/sync/API/clients) | Every phase gate | roadmap |
| O-4 | Measure unlock time on an iPhone PWA | Confirms Argon2id defaults (D-10) | crypto spec §4.2 |
| O-5 | Decide snapshot DEK wrapping (Q-5) | Blocks R2 snapshots only; export does not need it (ADR 0017) | crypto spec §14 |
| O-6 | Test the CLI on a real Mac. **Done 2026-11-27:** `tests/integration/cli_e2e.sh` passes on macOS (Keychain storage, agent, `ssh` through the agent, lock, revoke, export/restore). **Left:** what the Keychain prompt looks like, `urk agent install` (launchd) surviving log out/in, real `pbcopy` clearing (manual checklist §5) | P6 gate | `crates/cli`, `crates/ssh-agent` |
| O-8 | **Done 2026-12-25:** API, app and D1 are live on the owner's Cloudflare account (`scripts/deploy.sh`, settings in the git-ignored `deploy.env`). *Always Use HTTPS* is on for the zone (owner decision). **Left:** invite yourself | M1 | `docs/operations/deploy.md` |
| O-9 | Arrange the independent security review | Required before real credentials (M2) | crypto spec §13, threat model §6/§9a |
| O-12 | Check layouts on a real phone and tablet (Playwright covers desktop Chrome) | R-UX-1 | `docs/ux/screens.md` §8 |
| O-13 | Decide the remaining 2026-11-27 review finding: M-2 (before deploying to Cloudflare, check whether its request logs record the Authorization header; if so turn request logging off). M-1 was accepted on 2026-11-27 (threat model T-17); L-1 and L-2 are fixed | Review follow-up | `docs/security/reviews/2026-11-27-zero-knowledge-review.md` |
| O-18 | **Mac part done 2026-12-25** with a free Apple account (Personal Team, `Local.xcconfig` on the owner's Mac): the signed build stores its keys. Its profile expires every 7 days (rebuild: `docs/operations/alpha.md`). **Left:** the paid program for iPhone AutoFill, notarization and TestFlight | iOS extension on a device, release (N4, N6) | ADR 0020 |
| O-22 | Run the SSH agent from real Terminal `ssh` (manual §7): does macOS ask Terminal for access to another app's data when it connects to the socket in the app container (an unsandboxed test process did not)? If it does, the socket should move to an App Group container (needs the team id, O-18) | R-SSH-5 usability | `docs/architecture/ssh-confirm.md` |
| O-24 | **Crypto and key-handling review of N5 (required by CLAUDE.md before it counts):** N5.1 (`crypto-core` kind 0x08, vectors; an independent Opus read-through found the format correct), N5.2 (policy, `Full`/`VaultOnly` sessions, `password_required`), the BUK drawn in Rust and returned once (deviation from the design), and **accept or change ADR 0024** (delete BUK + wrap on any failure; the AutoFill extension may delete; profile pre-check copy; stated UI-only threat scope; built as the default). Then run manual §9 on devices (O-18) and note the boot-time prompt rate (risk R-4) | N5 is a crypto change | `docs/decisions/0024-*.md`, `docs/security/cryptographic-design.md` change log, `docs/architecture/biometric-unlock.md` §9 |
| O-27 | **Recorded, no action needed:** the owner decided on 2026-11-28 that a copied secret is cleared after **30 s** (was 90 s) in every native client, fixed (not a setting). Spec change logged in `docs/requirements/v1.md` §5 (R-ITEM-7, R-MAC-5); `ClipboardService.clearDelay` is the one constant; `urk item copy` changed too (same requirement). The web app cannot clear the clipboard and is unchanged. | Spec change | `docs/requirements/v1.md` |
| O-30 | **Decide the post-quantum proposal (ADR 0029, `docs/security/cryptographic-design-v2.md`; nothing is built):** the five questions in its §13 (hybrid signatures with an unaudited library, 256- or 192-bit Secret Key, clean break or upgrade, before or after M2, QR code on the kit). Acceptance also needs two edits to `CLAUDE.md`. | The formats can still change for free while only test data exists | `docs/decisions/0029-…` |
| O-31 | **Check the new icons, words and dialogs on a real iPhone, and the pages in the browser** (Mac look approved 2026-12-28). No illustration fits two places, so they show an icon: Settings while locked, and lists that are empty without their own picture | Look and feel | `docs/ux/ui-language.md` |
| O-33 | **Accept or change ADR 0031 (vaults that group items) and the update of ADR 0026 (website icons from Google).** Vaults are order, not protection: one password opens all. Icons: Google learns the host name of each website you type into a login, with your IP address; the Settings switch turns it off | The owner asked for both; the details are proposals | `docs/decisions/0031-vaults-that-group-items.md`, `docs/decisions/0026-item-icons.md` |
| O-32 | **Try Touch ID with your finger: the lock screen, the menu bar panel and the SSH dialogs** (the tests cannot; ADR 0030 accepted 2026-12-29): manual §7 "SSH agent with Also require Touch ID" and "SSH while locked" | Only a person can touch the sensor | `docs/operations/manual-test.md` |
| O-34 | **Look at the new design in the browser, on the Mac and on a real iPhone**, also in motion: the screenshots only show it standing still | Look and feel | `docs/ux/design-principles.md` §3.8 |
| O-29 | **Accept or change ADR 0028 (pre-approved applications for the SSH agent; built on its proposed defaults).** Decide: (1) approvals are kept across restarts and cover everything run inside the application; (2) they never apply to forwarded requests, and to a key with "Also require Touch ID" only when given with the finger (your request of 2026-12-30); (3) **iTerm with session restoration on and Homebrew `tmux` cannot be approved**, because the sandbox cannot read programs outside `/Applications` and the system folders; a read exception for those folders would fix it but widens the sandbox (not done). Then run the new row of manual §7 | Owner request 2026-12-25; weaker than asking each time | `docs/decisions/0028-*.md`, threat model T-32 |
| O-26 | **Accept or change ADR 0026 (item icons: stored inside the encrypted item, fetched directly from the site the user entered, no third-party service: automatically once, about 3 seconds after you stop typing a website in the editor (the site learns your IP then, even if you cancel; Settings switch, on by default), and on demand from the editor's icon menu; 24 built-in icons; letter tile for logins without an icon)**, then run manual §11 with a real https site (the fetch itself was tested with a stub and a local server only) | Owner request 2026-11-28; a new, user-initiated outbound request | `docs/decisions/0026-*.md`, data-model §1.7, threat model §7a |
| O-25 | **Accept or change ADR 0025 (unlock attempt throttling; built on its proposed defaults: 5 free wrong passwords, then 30 s, 1, 2, 5, 15 min cap; biometric unlock stays available and does not reset the counter; the AutoFill extension writes only `unlock-throttle.json`)**, then run manual §10 on the Mac and iPhone | Owner request 2026-11-28; adds a narrow write exception to ADR 0022 | `docs/decisions/0025-*.md`, threat model T-31 |
| O-23 | On a real iPhone (needs O-18): measure the AutoFill extension's unlock time and memory headroom (Argon2id 64 MiB) and run the manual §8 rows (Safari/app fill, Quick fill, app-switcher cover). If the extension is killed or too slow, ADR 0022's fallback applies (biometric-only in the extension, N5) | R-IOS-2/3 evidence | `docs/operations/manual-test.md` §8, `docs/architecture/ios-app.md` §6.3 |
| O-21 | Check the UrKey brand visually (web light/dark, macOS app, Dock icon) and, if you want sharper icons, add a 1024 px or vector master and rerun `scripts/brand/icons.sh` (today's icons are scaled up from about 300 px of the brand sheet). Also rerun `scripts/apple.sh uitest` while the screen is unlocked (2026-11-28 it could not activate the app: screen locked) | Visual check is yours (no UI capture); brand.md §2 | `docs/ux/brand.md` |
| O-28 | **Accept or change ADR 0027 (vault storage options), the V1.2 requirements draft and the folder protocol draft.** Three options (UrKey server, synced folder, this device only); folder for macOS + CLI + iOS/AutoFill; vaults can move; folder build in V1.2. **"This device only" is built for macOS (2026-12-25, §7): please review the crash-safe key change (`VaultSession+DeviceOnly.swift`), the recovery envelope kept on the Mac (T-34) and the setup texts.** Key trade-off to accept: a folder vault cannot cut off a lost device. Open questions: `folder-sync.md` §9. **§4 (no sign-up; admin-invited users with setup codes) is built** (2026-11-29, your "build it now"): please (1) review the Worker change (`handlers/auth.ts` `createAccount`, migration 0002) and `urkey-admin` (`cloud/workers/api/admin/`); (2) `urkey-admin --cloudflare` against the real D1: done 2026-12-25, works; (3) note the self-hosted Playwright run (`URKEY_E2E_APP_URL=…:8080`) can no longer create accounts. Both `http` findings of the review are fixed: the CLI (2026-11-29) and the Apple apps (2026-12-25) accept plain `http` only for this machine. | Owner request 2026-11-29 | `docs/decisions/0027-vault-storage-options.md`, `docs/requirements/v1.2.md`, `docs/architecture/folder-sync.md`, `docs/architecture/api.md` §Account creation, `docs/operations/selfhost.md` |
| O-15 | Decide whether to close the restore finding **N-1** at the protocol level: a rollback is not always detected (other devices' writes can raise `vault_seq` back past what a device saw); proposed: a per-account epoch in the change feed that a restore cannot reproduce. Today: a manual resync (web, CLI) is the documented repair. (N-2, the web app re-registering a device after a restore, is fixed) | Review finding N-1 | zero-knowledge review §7, `docs/operations/selfhost.md`, `docs/architecture/sync.md` §7.1 |

## Phases

| Phase | Status | Notes |
|-------|--------|-------|
| P0 Foundation | ✅ | Docs, ADRs, scaffolding, CI |
| P1 Crypto core | 🟡 | Done; O-1 and O-2 decided; gate needs O-3 (review), O-4 (iPhone timing) and one manual 10-min fuzz run (`gh workflow run fuzz.yml`) |
| P2 Local vault + web UI | 🟡 | Implemented and tested; gate needs O-3, O-12, the canary test |
| P3 Server, auth, devices | 🟡 | Implemented; prelogin timing to measure on a deployed Worker |
| P4 Sync | 🟡 | Implemented, 10,000-scenario simulation; D1 parallel-push stress test after deploy |
| P5 Recovery + rotation | 🟡 | Implemented and fault-injection tested; gate needs the owner review (O-3) |
| P6 CLI + SSH agent (macOS) | 🟡 | Implemented, real-sshd e2e on Linux, macOS CI build; real-Mac test is O-6 |
| P7 Hardening + release | 🟡 | CSP/TT, SW pinning, reproducible hash, export/restore, CI, runbook done; R2 snapshots (O-5), deploy (O-8), review (O-9) |
| M1 Personal testing | ⏸ | Server is live (O-8); starts when the owner signs in |
| M2 Real credentials | ⏸ | After P7, closed review findings (O-9) and owner approval |

## V1 requirements

From `docs/requirements/v1.md`. Evidence is the main test that covers each requirement.

### Account and recovery
| ID | Requirement | Status | Evidence |
|----|-------------|--------|----------|
| R-ACC-1 | Create account locally | ✅ | `vault-core` account tests; Playwright "create an account"; `cli_e2e.sh` |
| R-ACC-2 | Emergency Kit with confirmation | ✅ | Onboarding kit step (last 4 characters), Playwright |
| R-ACC-3 | Unlock with password; Secret Key from device storage | ✅ | WebCrypto-wrapped ASK (kind 0x06); Keychain/file store in CLI |
| R-ACC-4 | Offline unlock | ✅ | Playwright production project: offline reload + unlock |
| R-ACC-5 | Auto-lock + manual lock, keys zeroized | ✅ | `Core::lock`, idle timer, Shift+L; Playwright lock test |
| R-ACC-6 | Password change re-wraps VMK only | ✅ | account tests (containers unchanged); Playwright |
| R-ACC-7 | Secret Key rotation | ✅ | account tests; Settings › Security |
| R-REC-1 | Recover with Recovery Key only | ✅ | Playwright recovery test |
| R-REC-2 | Recovery forces new password, Secret Key, Recovery Key | ✅ | `setup_after_recovery`; Playwright |
| R-REC-3 | Recovery Key rotation, atomic | ✅ | D1 guarded batch; lost responses resolved by re-reading the account; fault injection in `e2e/fault.spec.ts` |
| R-REC-4 | Clear guidance on each secret | ✅ | UX copy per `docs/security/recovery.md` |

### Authentication and devices
| ID | Requirement | Status | Evidence |
|----|-------------|--------|----------|
| R-AUTH-1 | Login by signing a challenge | ✅ | Worker tests; CLI + web sign-in |
| R-AUTH-2 | Recovery login with recovery auth key | ✅ | Worker tests; Playwright recovery |
| R-AUTH-3 | Per-device keys, device-bound sessions | ✅ | Non-extractable WebCrypto Ed25519; refresh signed by device key |
| R-DEV-1 | Device register / list / revoke | ✅ | `cli_e2e.sh` revoke → `device_revoked` |
| R-DEV-2 | New-device notice on other devices | ✅ | Security events + Activity tab |
| R-DEV-3 | VMK rotation | ✅ | sync rotation rebase; Playwright vault-key test |

### Vault items
| ID | Requirement | Status | Evidence |
|----|-------------|--------|----------|
| R-ITEM-1 | Login, Secure Note, SSH Key items | ✅ | `vault-core` item tests; editor |
| R-ITEM-2 | Encrypt before any storage or upload | ✅ | IndexedDB inspection test; export plaintext check |
| R-ITEM-3 | Local search | ✅ | `vault-core::search`; search box |
| R-ITEM-4 | Mask / reveal / copy with feedback | ✅ | Playwright (masked until reveal, DOM check) |
| R-ITEM-5 | TOTP (RFC 6238) | ✅ | RFC vectors; live code in UI |
| R-ITEM-6 | Password generator | ✅ | χ² on 10⁶ samples; EFF wordlist |
| R-ITEM-7 (S) | Native clipboard clearing | ✅ | `urk item copy` clears after 30 s if unchanged (`cli_e2e.sh`); real `pbcopy` on macOS is in the manual checklist |
| R-ITEM-9 (S) | Vaults that group items | ✅ | ADR 0031 (Proposed, O-33); `client-core` `vaults_group_items`, `export` restore test, `ModelTests`, `App.test.tsx`; the CLI only lists |

### Sync
| ID | Requirement | Status | Evidence |
|----|-------------|--------|----------|
| R-SYNC-1 | End-to-end encrypted sync | ✅ | two-device Playwright + CLI e2e |
| R-SYNC-2 | Offline edits queue and sync later | ✅ | outbox; simulation |
| R-SYNC-3 | Optimistic concurrency, conflicts keep both | ✅ | simulation (10,000 scenarios); conflict UI |
| R-SYNC-4 | Authenticated tombstones, 90-day retention | ✅ | tombstone containers; scheduled retention job |
| R-SYNC-5 | Idempotent mutations | ✅ | idempotency log; Worker tests |
| R-SYNC-6 | Stale devices / old schema handling | ✅ | 410 resync, `min_client_version`, read-only newer schema |

### SSH and CLI (macOS)
| ID | Requirement | Status | Evidence |
|----|-------------|--------|----------|
| R-SSH-1 | Import OpenSSH keys (Ed25519, ECDSA P-256) | ✅ | `vault-core::ssh` tests; web + CLI import |
| R-SSH-2 | SSH agent on a Unix socket | 🟡 | `cli_e2e.sh` with real sshd on Linux and (2026-11-27) on a real Mac; launchd install still to check (O-6) |
| R-SSH-3 | Keys only while unlocked | ✅ | `cli_e2e.sh`: ssh fails after `urk lock` |
| R-SSH-4 | CLI commands | ✅ | `urk init/account/login/unlock/lock/status/sync/item/ssh/device/agent/export/restore/forget` |
| R-SSH-5 (S) | Per-use signing confirmation | ✅ (almost) | V1.1 N3: Rust + Swift tests, UI test (prompt Deny/Allow/lock); manual: real `ssh` (§7) |

### Security
| ID | Requirement | Status | Evidence |
|----|-------------|--------|----------|
| R-SEC-1 | No secrets in logs, URLs, errors | ✅ | canary test (`e2e/canary.spec.ts`): console, titles, URLs, request bodies, DOM/attributes, web storage; storage inspection; fixed errors |
| R-SEC-2 | Versioned formats with algorithm ids | ✅ | containers, item `schema`, export `version`, API `/v1` |
| R-SEC-3 | Reviewed crypto libraries only | ✅ | RustCrypto; OpenSSL banned |
| R-SEC-4 | Cross-platform test vectors | ✅ | native ↔ WASM ↔ Python |
| R-SEC-5 | `cargo deny` + `pnpm audit` in CI | ✅ | CI |
| R-SEC-10 | Strict CSP, no third-party scripts | ✅ | `_headers`; Playwright production checks for violations |
| R-SEC-11 | Reproducible web build + published hash | ✅ | CI builds twice; About shows the hash (publishing is part of O-8) |
| R-SEC-12 (S) | Service worker bundle pinning | ✅ | `src/sw/sw.js`; update needs approval |
| R-SEC-13 | Separate app and API hosts | ✅ | two Workers on their own custom domains, `workers.dev` off; CORS and CSP checked on the live hosts (2026-12-25) |

### UX
| ID | Requirement | Status | Evidence |
|----|-------------|--------|----------|
| R-UX-1 | Responsive desktop / tablet / phone | ✅ | breakpoints at 1199/767 px; real devices O-12 |
| R-UX-2 | Keyboard + accessible labels | ✅ | shortcuts; axe in Playwright (no serious issues) |
| R-UX-3 | Lock / sync / device state indicators | ✅ | sync indicator, lock screen, revoked screen, update banner |
| R-UX-4 | Original design system | ✅ | tokens + components in `apps/web/src/ui` |

## V1.1 requirements (native apps)

| ID | Status | Evidence |
|----|--------|----------|
| R-NAT-1 | ✅ | `client-core` shared by `wasm-bindings` and `apple-ffi`; web e2e unchanged and green |
| R-NAT-2 | ✅ | `apple-ffi` has no function returning a VMK, DEK, KEK or key; secrets go in as bytes; `reveal` is the only path out for a concealed value |
| R-NAT-3 | ✅ | Swift tests open the Secret Key vectors and RFC 6238 through the core, on macOS and the iOS simulator |
| R-MAC-1 | ✅ (almost) | 4 UI tests + unit/e2e tests: create, sign in, recover, unlock, list/search/sort, view, edit, generator, delete, key changes, devices, export/restore. Gaps: TOTP / SSH import / Settings UI tests, undo for delete |
| R-MAC-2 | ✅ | Keychain store with the required attributes, tested for failure modes and the debug fallback. The attribute, access group, App Group and biometric-item tests pass in a team-signed build (2026-12-25) |
| R-MAC-3 | ✅ (almost) | N5: kind 0x08 wrap + vectors (native/WASM/Python), policy, vault-only sessions, UrkeyKit storage + service, lock screen and Settings, e2e against the real Worker; **crypto/key-handling review by the owner required**; manual §9 (Touch ID Mac, team-signed); macOS UI test `BiometricUITests` passes (2026-11-28) |
| R-MAC-4 | ✅ | Unit tests for every trigger; UI test: real idle auto-lock; manual: sleep / screen lock / user switch (§7 of the manual checklist) |
| R-MAC-5 | ✅ (almost) | Unit tests of the clear logic and the `NSPasteboard` adapter, UI test of the copy toast. Manual: a clipboard manager skipping concealed copies |
| R-SSH-5/7 | ✅ (almost) | N3 (ADR 0023): `Confirm` hook, hosted agent, prompt naming the key and the requesting program (pid + `proc_pidpath`), UI test; manual: real `ssh` and Touch ID (§7) |
| R-SSH-8 | ✅ (almost) | ADR 0028 (proposed, O-29): signature-checked application list, "Always allow from …" in the prompt, Settings › SSH; policy, signature and settings tests; checked in the sandboxed app with real OpenSSH and a local `sshd` (approve, no second prompt, forwarded still asks, remove asks again); manual §7 |
| R-SSH-9 | ✅ (almost) | ADR 0030: the agent listens while locked and asks to unlock; Touch ID inside the one dialog; follows the key's settings. Rust, policy and dialog tests; a real `ssh-keygen` signs in the run that raised the unlock; UI test (unlock dialog, Cancel); manual §7 |
| R-IOS-1 | ✅ (almost) | N4.1–N4.3: iPhone/iPad screens (no SSH agent, no export), 3 iOS UI tests, hosted tests on the simulator; manual §8 |
| R-IOS-2 | ✅ (almost) | N4.5: `UrkeyAutoFill` extension (passwords + one-time codes), session/model tests, Rust matching with the official PSL vectors, security review fixes; real Safari/app fill is manual §8 (device, O-18) |
| R-IOS-3 | ✅ (almost) | extension unlocks on its own per request, never fills without interaction, locks on every exit incl. a close during unlock (tested); read-only store writes nothing (tested) |
| R-IOS-4 | ✅ (almost) | N4.6: Quick fill off by default, registers only site/username/item id, removed on off/sign-out/revoke/recovery (tests); threat-model T-30; the writer is the app (clarification of the wording, flagged) |
| R-IOS-5 | ✅ (almost) | N5, same as R-MAC-3 plus the AutoFill extension path (no Argon2id); iOS UI test passes; manual §9 on a device |
| R-IOS-6 | ✅ (almost) | background/device-lock auto-lock, privacy cover; manual §8 |
| R-REL-1 | 🟡 | CI macOS job builds, tests and builds the app; UI tests on request; **not run on GitHub yet** |
| R-REL-2 | ⏸ | Owner: Apple account, signing, TestFlight (N6) |
| R-REL-3 | ✅ | No third-party Swift packages; UniFFI (MPL-2.0) is the only new dependency family |

## Other open items

- No spec changes are pending owner approval. Decided on 2026-11-27: O-1 (Recovery Key grouping) and
  O-10 (ADR 0017, encrypted export) approved; O-2 decided as "no `Debug`" on secret types.
- **Mac toolchain, fixed 2026-12-25:** release-profile Rust builds failed on this Mac because the macOS 27.2 loader refuses
  proc macros that cargo stripped ("mis-aligned LINKEDIT string pool"). `[profile.release.build-override] strip = "none"` in
  `Cargo.toml` fixes it; it affects build tools only.
- The `urkey` cloud environment could also install `openssh-server` for `cli_e2e.sh`. In this
  session it was already present.

## Session log

Newest first. One short entry per session: what changed, where it stopped.

- **2027-01-01** — Version 0.1.6, `UrKey-0.1.6.dmg` (SHA-256 `6c094f5c…`) and `urk-0.1.6-macos.tar.gz`, both built from `620b87c` (tag `v0.1.6`) by `scripts/release.sh`.
- **2027-01-01** (a) — Mac, Quick Access: the wide search bar shows the menu bar glyph and "UrKey" at its right end (owner: it only said "Search logins", not which app was open). Tested: all 25 app-hosted Mac tests, light and dark renders. Before the pull request for 0.1.6, every step of `scripts/dev.sh check` passed (the end-to-end part from a copy of this tree on other ports, because the local API was in use), except the independent Python vector check, which was skipped (packages not installed); Swift package tests pass on the Mac and an iPhone simulator. **Not run:** the Mac click-through (`scripts/apple.sh uitest`), VoiceOver.
- **2026-12-31** (a) — Mac: closing the last window also removes the Dock icon while the menu bar item is shown (`Urkey/DockPresence.swift`, owner request); opening a window brings it back. Locking and clearing the clipboard on quit moved from the main window's view to `AppBootstrap`, because the window may be closed then. App-hosted test for closing and reopening. **Not run:** the Mac click-through; manual §7 rows.
- **2026-12-30** (l) — Mac, Quick Access shortcut (owner: "didn't work"): it did nothing on macOS 27, and neither did Esc or Return's closing, because all three clicked the button of SwiftUI's `MenuBarExtra` from code and that button has no action any more. UrKey now has its own menu bar item and panel (`Urkey/MenuBarPanel.swift`). The shortcut is ⌥⌘\ (owner) instead of ⌃⌥Space (macOS: keyboard language) and ⌘⇧\ (Safari: tab overview); an earlier choice counts as the new one. The shortcut opens the panel where Spotlight does, as a short bar (540 × 56) that opens its results and the keys below it (owner); the menu bar item keeps the small one below it. Neither lists recent logins any more (owner), so the memory of the last used items is gone from the code. New app-hosted `QuickAccessShortcutTests` from the shortcut's event to the open panel. **Not run:** the Mac click-through (`scripts/apple.sh uitest`), a real key press, a second display, full screen (manual §7).
- **2026-12-30** (k) — Mac, menu bar panel (owner: "build both"): Return copies the password and closes the panel, ready to paste; ⌘U copies the username and ⌘T the one-time code of the highlighted login, and the panel stays open. The keys wait for a search that is still running, so they never copy from the rows of an older query (`menu-bar-quick-access.md` §3 rule 8). Tested: Swift package tests (321 + 4 + 255 on the Mac, also on an iPhone simulator), all 21 app-hosted Mac tests, one of which sends the keys to the real panel view; renders. **Not run:** the Mac click-through (`scripts/apple.sh uitest`), the global shortcut pressed for real, closing the real menu bar window with Return (both did not work: entry (l)).
- **2026-12-30** (j) — Mac, SSH dialogs (owner request): "Always allow from <app>" also for keys that require Touch ID, as a checkbox before touching; only the finger can create such an approval, Settings › SSH shows it, and turning "Also require Touch ID" on again ends it (ADR 0028 "Change of 2026-12-30", O-29). The panels open in the middle of the screen, and Deny is red. Tested: Swift package tests (321 + 4 + 252 on the Mac, also on an iPhone simulator), all 20 app-hosted Mac tests with the screen unlocked (so also the 4 Keychain ones that entry (i) left open), light and dark renders. **Not run:** the Mac click-through (`scripts/apple.sh uitest`), a real finger with a real `ssh`.
- **2026-12-30** (i) — The Mac's look on the web and the iPhone (owner request). Web: floating panels, item cards, code tiles, the overview, pills, a page that scrolls on phones. iPhone and iPad: item page, editor and generator are now the Mac's views (`Urkey/Panels.swift`, `Urkey/ItemChrome.swift`, renamed from `Mac…`), three type cards above the items, cards and pills in forms and sheets; new there: editing tags, the dates footer. Copying shows no toast on any of them, the field lights up (`Toast.swift` is gone). Tested: the parts of `scripts/dev.sh check` except the Python vector check (its packages are not installed; the 28 browser tests ran against a copy on other ports, 8787 was in use), Swift package tests (318 + 4 + 249), the 8 iPhone UI tests and the light and dark click-through on a simulator, Mac renders unchanged. The click-through failed twice on one simulator at unlocking after a wrong password, with its Vietnamese keyboard on; not reproduced since (the typed text and the unlock were right each time), cause not proven. **Not run:** 4 of the 18 app-hosted Mac tests failed because the screen was locked (Keychain error -25308) and need a rerun; the Mac click-through; iPad, the largest text sizes and VoiceOver by hand; the iPhone's AutoFill settings page is empty in test mode, so it has no picture.
- **2026-12-30** (h) — Mac, from the owner's hand testing: a copied field fills its part of the card without a border; the sidebar shows 5 tags with "Show all" below, after Tools; the menu bar panel shows the 3 logins used or edited last instead of 8, with copy buttons for the username and the one-time code (new icons `user-round`, `timer`), the password on a click on the row, and tooltips drawn by the panel.
- **2026-12-30** (g) — `scripts/dev.sh mac --demo` opens UrKey Dev signed in and unlocked with the seeded account (owner request). The code is compiled only with `URKEY_DEV_APP`, because the public download is a Debug build too; `check_public_app` refuses an app that has it. The fake keys are in plain files of the test app, so that macOS does not ask for Keychain access after each build. Replaces `apple.sh demo-signin`, which signed in the app build that shares the owner's real data. New `apple.sh demo-test`.
- **2026-12-30** (f) — Mac: the Settings window closes when the account or vault is removed, and the main window comes forward (it stayed open and asked to unlock a vault that was gone); opened before setup it says "Set up UrKey". New hosted test `SettingsWindowTests`.
- **2026-12-30** (e) — `scripts/dev.sh seed` makes a fuller demo account (owner request): 33 items in 5 vaults, icons, one-time codes of every kind, old passwords, SSH keys, 4 devices (one removed) and security events; the seed checks it all from a second device. Conflicts are made by hand; the steps in `target/test-account.txt` have not been tried.
- **2026-12-30** (d) — The app of `scripts/dev.sh mac` / `scripts/apple.sh app` opened the owner's real vault: with a team in `Local.xcconfig` it had the bundle id, app group and Keychain group of the installed app. It is now "UrKey Dev" (`dev.urkey.app.dev`), ad-hoc signed, with its own sandbox and Keychain service, in `target/apple/DerivedData-Dev`; the script refuses a build that names the shared groups. The app that hosts the unit tests runs in test mode, so it no longer opens the real vault either (it did, locked). Consequence: UrKey Dev has no Touch ID unlock. Tested: build, launch, 17 app-hosted tests. A build run from Xcode still shares the data.
- **2026-12-30** (c) — The rest of the Mac in the new look (owner request): Settings, menu bar panel, SSH dialogs, conflict window, setup screens, Emergency Kit and sheets. Copying on the Mac shows no toast any more: the copied field (or the login's row in the menu bar) lights up, says "Password copied · Clears in 30 s" and fades; VoiceOver hears it. The iPhone is unchanged. Tested: Mac app-hosted tests (17, without the slow biometric one), Swift package tests (318 + 4 + 246), iPhone build, light and dark renders. **Not run:** the Mac click-through (`scripts/apple.sh uitest`; its copy checks now look for the lit field), the iPhone tests, VoiceOver by hand. Devices with several entries, and the sheets for passwords and SSH import, have no render.
- **2026-12-30** (b) — Second, bolder pass of the new look, Mac first (the owner found the first one too small; sample in `target/design-ref`, git-ignored): the window is a soft page with floating panels, a gliding highlight in the sidebar and list, an overview while no item is open, one-time codes as large tiles, a larger generator page with its own slider and segments, pill buttons also on the lock and welcome screens (design-principles §3.8, native-ui-refresh "Changed 2026-12-30"). On the iPhone only the field labels changed (grey). Tested: Mac app-hosted tests (17, without the slow biometric one), Swift package tests (318 + 4 + 246), iPhone build, light and dark renders. **Not run:** the Mac click-through (`scripts/apple.sh uitest`), which matters here because the sidebar and the list are no longer system lists; VoiceOver by hand. Next: the owner's look (O-34), then the iPhone and the web.
- **2026-12-30** (a) — The two iPhone findings of (l) were two app bugs, both fixed. (1) VoiceOver could not reach the entries of any menu with our icons (New, More, the title menu): iOS hides a whole menu entry when its image is decorative. `Label(_:icon:)` now gives the icon an empty label (`AppIcon.swift`, rule in `ui-language.md` §1); identifiers unchanged. Same on iOS 27.0 and 27.1. (2) With unsaved changes in the editor, a tap on another tab showed that tab and no question; the question waited in the Vault tab. The draft was never thrown away without an answer. `UnlockedTabs` now goes back to Vault and asks at once. Tests: new `testAnotherTabAsksBeforeADraftIsDiscarded`; the keyboard helper waits until the keyboard stands still and closes the typing tip of a new simulator. `scripts/apple.sh shots ios --debug` (68 images, light and dark, on a new simulator), `scripts/apple.sh uitest --ios` (8 tests) and the app-hosted Mac tests pass; port 8787 was in use, so they ran from a copy of this checkout on other ports. Not checked: VoiceOver itself on a real iPhone.
- **2026-12-29** (n) — Web homepage is information only (owner request): `/` shows it at once to everyone, without the core worker, browser checks or a request to the server; the vault is at `/#vault` and starts on "Sign in" (screens.md §1, §3.1). Changed for existing users: a browser that holds a vault now opens on the homepage, not the lock screen, unless `/#vault` is opened. Two browser tests corrected (the phone setup form on an open server; the offline note, which matched its list row too).
- **2026-12-29** (m) — Web: when the app can't start it says why (WebAssembly blocked, no storage, or a saved vault this version can't read) instead of one sentence that blamed the browser for everything. Reproduced with an account saved before `rauth_pk` was added (2026-11-27): such a vault can't be opened by the current version; there is no migration, the user clears the site data and signs in again.
- **2026-12-29** (l) — New look (owner request with a sample of cards and motion; design-principles §3.2, §3.8), not in a release: borderless cards with larger corners, one highlight that slides (web sidebar, list, tabs; Mac menu bar panel), codes and generated passwords that roll, a check on Copy, coloured digits and symbols in passwords in the apps too, Reduce Motion respected everywhere, no library added. Web: Settings as rows, its pages and the generator without the empty list beside them, a bar at the bottom on phones, letter tiles in the colours of the apps. iPhone: an item's fields in one card. Found and not fixed, both also in the code before this change: on the iOS 27.0 simulator the entries of the New (+) menu have no accessibility label, so `scripts/apple.sh shots ios` stops there (check VoiceOver on a real iPhone), and after "Keep editing" a tap on another tab does not ask about the draft again in `ScreenshotUITests`. `scripts/dev.sh check` (28 Playwright tests), the Swift package tests on the Mac and the app-hosted Mac tests pass; the click-through tests of the Mac app (`uitest`) were not run.
- **2026-12-29** (k) — 0.1.5 is GitHub's latest release instead of a pre-release, so the repository's front page shows it; `scripts/release.sh` publishes the next versions the same way (owner decision). The title and notes still say alpha, test data only.
- **2026-12-29** — Version 0.1.5, `UrKey-0.1.5.dmg` (SHA-256 `59068933…`) and `urk-0.1.5-macos.tar.gz`, both built from `59bbf08` (tag `v0.1.5`) by `scripts/release.sh`.
- **2026-12-29** (j) — SSH agent of the Touch ID build fixed: it could not start ("The SSH agent could not start.") since that build keeps its socket in the App Group container. macOS refuses a sandboxed app any chmod of that folder, also one that changes nothing, and `ssh_agent::server::bind` always did one. It now does so only when others have access. Found by a small sandboxed test program with its own group; an ordinary program reaches a socket there. The agent of a build without a team was not affected.
- **2026-12-29** (i) — Branches: work on `dev`, pull request to `main`, version and tag on `main` by `scripts/release.sh`, which refuses commits that did not come through a pull request, makes its unpublished commits again when `main` moved, and brings `dev` along. The search for private values is now `scripts/release/private.sh`, run before `dev` is pushed, and also looks at commits that a later one undid.
- **2026-12-29 (h)** — Vaults (owner request, R-ITEM-9, ADR 0031 Proposed): an encrypted record names the vault, items point to it, Personal is the default; choose, make, rename, delete and move in the Mac, iPhone and web apps, `urk vaults` and `item list --vault`. Website icons come from Google's icon service first, then the site, with 5 s per request and 10 s in all (owner request, ADR 0026 updated, threat model §7a), and always have round corners. The version is 0.1.5 (build 6), installed on the owner's Mac and not published: the website, installer and README still offer 0.1.4 until `scripts/release.sh 0.1.5`. Not run: the click-through tests; no look on a real iPhone.
- **2026-12-29 (g)** — With Touch ID unlock on, the Mac's lock screen and menu bar panel wait for the finger as soon as they are in front, inside our own window; "Use master password" shows the field (owner request; `docs/architecture/biometric-unlock.md` §5, changes Q-N5-8 for the Mac only). They stop when the window loses the focus, the screen locks or the Mac sleeps. Package tests pass; the click-through tests and a real finger (O-32) are open. Later the same day: the lock screen keeps its picture and shows Touch ID in place of the password field, and the fingerprint no longer flickers (macOS reports a still window as covered; §5).
- **2026-12-29 (f)** — The light accent is the azure of the icon (`#0A6BC7`, was `#1756E6`) in the web app and the native apps (owner request; `docs/ux/brand.md` §3); dark stays cyan. The Mac's menu bar panel has a solid background, so its text is no longer blended and rough. The live website shows the new blue after the next deploy.
- **2026-12-29 (e)** — Mac app (owner request): the version is beside the sync state in the sidebar; the password generator is a page of its own in the sidebar (Tools) and opens from the menu bar panel (wand, ⌘G). Drafts, the open item and the search survive the Generator page. The Mac generator is one small panel (about 250 pt high instead of 540) in the page, the menu bar and the editor. New UI tests are written and compile; not run yet.
- **2026-12-29 (d)** — The SSH dialogs have one centered layout (owner request): while Touch ID waits, Apple's fingerprint is the picture at the top; who asks and the keys are in one card; buttons across the full width (`docs/ux/ui-language.md`). The SSH UI test passes (Deny, Allow, lock, unlock with the password, Cancel); the fingerprint itself is the owner's to look at (O-32).
- **2026-12-29 (c)** — Build choice for the Mac app (owner request): `scripts/apple.sh app --touch-id` (signed with the Apple team of `Local.xcconfig`) or `--no-touch-id` (no Apple account, never expires). The app shows what its build can do: without a team, Settings has no Touch ID switch but one sentence why.
- **2026-12-29 (b)** — SSH asks to unlock (owner request; ADR 0030, accepted the same day as built; R-SSH-9, O-32). Before, a locked Mac app closed its socket, so `ssh` failed and nothing said why. Now the agent listens without keys while locked and shows one dialog (Touch ID or master password); the same `ssh` goes on. Touch ID is inside the Allow dialog instead of a second system window. Both follow "Ask before each use" and "Also require Touch ID". Checked that Apple's embedded Touch ID view waits and draws in our kind of panel; a real finger is the owner's to try. All Mac UI tests pass (2 skipped, they need a special server); six first failed because another app's window covered UrKey or the test connection dropped, and passed when run again.
- **2026-12-29 (a)** — Apple test script safe and reliable. `scripts/apple.sh build` now deletes only the folders it writes (`headers`, `macos`, `swift`), so a signed build in `target/apple/DerivedData-Signed` survives (checked with a marker). The two auto-lock tests that failed now and then had found real bugs in `AutoLock`: a poll or system event that had already woken its task could still lock after `stop()` (so also right after the next unlock), and a system event just after `start()` could be lost. Both fixed, with tests that fail on the old code. The timer tests of `UrkeyKitTests` and `UrkeyAppModelTests` now wait for the timer instead of 40 ms; a timer that started late made them fail or hang the simulator run. `scripts/apple.sh test --debug` passes, then 3 more simulator runs in a row pass (owner decision: 3, not 10).
- **2026-12-28 (a)** — One UI language (owner request, `docs/ux/ui-language.md`): Lucide icons by meaning on web and in the Apple apps, reworded buttons, one confirmation pattern. New: deleting from a list row and leaving an editor with changes ask first. Mac: Cancel/Save moved from the toolbar to above the item, New is a labelled button, licenses in Settings › About. `scripts/dev.sh check` passes (28 browser tests). Apple package tests pass on macOS; on the iPhone simulator one of two older auto-lock timing tests fails now and then (`aPollInTheBackgroundLocksWithTheBackgroundReason`, `aStoppedWatcherNeverLocks`; code not touched here, 2 of 4 runs all green). In-app tests pass on the Mac and the iPhone simulator. Mac UI tests: 12 pass, 2 skipped (they need their own server setup); iPhone UI tests not run.
- **2026-12-26 (t)** — `scripts/release.sh <version>` does a whole release and publishes only after a typed "yes"; `--rehearse` stops before that (owner request, `docs/operations/release.md`).
- **2026-12-26 (s)** — Version 0.1.4, `UrKey-0.1.4.dmg` (SHA-256 `5823398b…`) and `urk-0.1.4-macos.tar.gz`, both built from `adf3f30` (tag `v0.1.4`): the DMG window, the licenses in the app and the installer's colors and question.
- **2026-12-26 (r)** — The DMG opens in a designed window: large UrKey icon, arrow, Applications (`scripts/release/dmg.sh`, owner request). The licenses moved from the DMG into the app. Released in 0.1.4.
- **2026-12-26 (q)** — `install.sh` names each step, shows both checksums and, in a terminal, a progress bar and colors. After the Mac app it asks whether to open it; the "test data only" line at its end is gone (owner requests; README, website and app still say it).
- **2026-12-26 (p)** — Landing page: a page that stays open looks for a new release every minute and moves to it by itself (owner request; R-SEC-12 change log). A browser with a vault still asks.
- **2026-12-26 (o)** — Web app: "Update now" could do nothing. If the old service worker gets a request or message in the very moment of the switch, Chromium can keep the new one in `waiting`. Asking again doesn't help and a reload can hang; closing every tab always works, so after 3 s the banner now says that (`sw/register.ts`), and the button shows "Updating…". The browser itself can't be fixed from here. `update.spec.ts` caused most of its own failures by polling the old worker; it no longer does (100 of 100 passed).
- **2026-12-26 (n)** — Version 0.1.3, `UrKey-0.1.3.dmg` (SHA-256 `ad579fe4…`) and `urk-0.1.3-macos.tar.gz`, both built from `e42b2eb` (tag `v0.1.3`). New for users: the version on the welcome screen.
- **2026-12-26 (m)** — Installer for the Mac, served by the web app at `/install.sh` (owner request): `… | sh -s -- app` installs the Mac app, `… | sh` installs `urk`. `scripts/release/cli.sh` builds the `urk` download; the test runs in `dev.sh check`. `/agent-install.md` and a message to copy (README, each guide on the landing page) let an AI agent do the installation without seeing passwords, keys or codes. **For the owner:** the threat model (§10, T-3) now says that installing this way trusts the site once. Live since 2026-12-26.
- **2026-12-26 (l)** — Landing page (owner request): the Mac download moved to the first view, GitHub's mark on the repository link in the top bar, and the note "Not post-quantum yet: signing in" removed. The claim still names the vault only (a test checks it); `README.md` keeps the limit.
- **2026-12-26 (k)** — Mac and iPhone apps: the welcome screen shows the version at the bottom, right on the Mac and centered on iPhone (owner request). Released in 0.1.3.
- **2026-12-26 (j)** — Apple apps: the server comes from the build (`URKEY_API_ORIGIN`; the DMG takes it from `deploy.env`) and is not shown.
  "Use my own server" in the create, sign-in and recovery forms replaces it; the address is tidied and checked before anything is sent
  (native-apps.md §8.2 question 4). Before, the download pointed to `localhost` and a trailing slash broke sign-in.
  Version 0.1.2; `target/release-mac/UrKey-0.1.2.dmg` built from `913d852`, SHA-256 `4a9aad61…`, published as the GitHub release `v0.1.2` (tag on
  that commit) and the web app deployed, both at the owner's request. Mac UI tests not re-run; the iPhone ones pass.
- **2026-12-26 (i)** — Mac app: a vault saved by an earlier ad-hoc build could not be removed ("Something went wrong" on the lock
  screen), because the login keychain refuses to delete another build's items (-25244). `KeychainSecretStore` now deletes them
  (native-apps.md §2.2); a new test fails without the fix. Released in 0.1.2.
- **2026-12-26 (h)** — The landing page has its own phone layout (`landing/PhoneLanding.tsx`, screens.md §3.1): 4.8 screens instead of 22, swipe cards, bottom sheets, a bar at
  the thumb. Tried in Safari on the iPhone simulator and in Playwright (`e2e/landing.spec.ts`).
- **2026-12-26 (g)** — Open setup codes at the owner's request (ADR 0027 §4a, migration 0003): any email, limited by the number of accounts, no end date.
  `urkey-admin code add|list|cancel`, also through `scripts/deploy.sh admin`. Tried on a real self-host server with `urk`. **Live since 2026-12-26** (migration
  0003 and the API); one code for 5 accounts was made at the owner's request. The landing page has setup steps for each of the four places (`landing/guides.tsx`).
- **2026-12-26 (f)** — Fixed: the deployed web app called itself `0.0.0` (landing page footer, Settings › About, device list), because `scripts/deploy.sh` builds without
  `pnpm` and the version came from `npm_package_version`. `vite.config.ts` now reads `package.json`.
- **2026-12-26 (e)** — Menu bar panel redesigned at the owner's request (`docs/ux/menu-bar-quick-access.md` §7): pictures, the next step and one button
  while locked or not set up, a slim bottom bar, a height that fits the rows. Version 0.1.1; `target/release-mac/UrKey-0.1.1.dmg` built from `58e40bd`, SHA-256 `1d6e0384…`,
  published as the GitHub release `v0.1.1` (tag on that commit). Web app deployed at the owner's request.
- **2026-12-26 (d)** — First GitHub release, `v0.1.0` (pre-release, tag on `dad29ae`), at the owner's request: `UrKey-0.1.0.dmg` and `SHA256SUMS`, built by the
  new `scripts/apple.sh dmg` (`docs/operations/release.md`). Ad-hoc signed and **not notarized** (needs the paid program, O-18); it is the Debug configuration, because
  a Release build without a team id cannot keep its keys (`native-apps.md` §2.2, unchanged). No Touch ID unlock, server fixed to `localhost:8787`. **Owner: please confirm
  this is acceptable for a public alpha.** The landing page shows the same version, the download and its checksum (`download.json`, checked by a test). All 12 Mac UI tests pass.
- **2026-12-26 (c)** — The signed Release Mac app is rebuilt with the new pictures and the device-only option; its profile expires on 2027-01-01.
- **2026-12-26 (b)** — CLI: `urk device revoke`, `item get` and `item copy` accept an id that starts with `-` (about 1 in 64; it was read as an option, which also failed
  `cli_e2e.sh` at random). Unit test added.
- **2026-12-26 (a)** — Landing page with pictures instead of text at the owner's request: ten animated diagrams (`apps/web/src/landing/scenes.tsx`), eight illustrations, a pause
  button, nothing moving off screen or with reduced motion (`screens.md` §3.1). Same claims and limits, fewer words.
- **2026-12-25 (n)** — All 29 picture sets of the Mac and iPhone apps and the four landing page pictures redrawn as vectors at the owner's request
  (sharp on Retina, solid cards in dark mode; `brand.md` §5.2, `scripts/brand/vector-art.mjs`). Same scenes, screens and sizes. Owner: check the look.
  App-hosted Mac tests re-run on 2026-12-26: 15 pass.
- **2026-12-25 (m)** — README rewritten for people who find the project (what it is, features, installation, security), with iPhone simulator images in
  `docs/assets/`; branch `main` created. The Docker, Mac app and CLI install steps were run as written, Docker and Mac from a fresh clone. `main` is the default branch.
  The owner chose the **MIT license** (`LICENSE`); the bundled word list and Public Suffix List keep theirs. The landing page links to GitHub in its header.
- **2026-12-25 (l)** — **"This device only" works in the macOS app** (owner request; ADR 0027 §7, R-STO-14, parts of R-STO-5/6): setup without
  email or server, recovery on the Mac, key changes that survive a crash, typed deletion, backup reminder. Profile version 2, new T-34. Landing page
  updated. Not offered by iOS, the CLI or the web app. The full `scripts/apple.sh uitest` passes, with the flow over the real Keychain.
  Its first run found two bugs, both fixed: the backup reminder pushed the vault out of the window, and after deleting a vault the app showed the last form
  instead of Welcome. The full run makes 11 accounts and the Worker allows 10 an hour, so the script now starts a fresh Worker for the last class.
- **2026-12-25 (k)** — A release installs only if every file matches its hash, and missing files are `404` instead of the page (Cloudflare and Caddy). Found in the
  live check of (j): in the seconds after a deployment a browser could have pinned a wrong file. The Caddyfile was run in Docker in session (l): works.
- **2026-12-25 (j)** — The landing page takes a new release by itself (R-SEC-12 changed at the owner's request, `v1.md` §5); a browser with a vault still asks.
  New `update.spec.ts` covers both, an open form and a vault made in another tab.
- **2026-12-25 (i)** — Landing page: "Read the code, check the release" with the GitHub links, version and running release hash. GitHub has no release, tag
  or license yet, and the page says there are no downloads. The branch was pushed at the owner's request (first push since V1.1 began).
- **2026-12-25 (h)** — Checked "harvest now, decrypt later" against the spec and code: the vault is safe, no public-key encryption is involved (new T-33 and
  threat model §6a; self-review). Landing page: zero-knowledge and post-quantum sections, with what the server can see and what is not covered.
  New draft rule R-PQ-10, mainly for QR device approval (R-DEV-4).
- **2026-12-25 (g)** — Landing page: "Choose where your vault lives" shows four options at the owner's request. This device / synced folder is
  labelled "Planned" because ADR 0027 §1–§3 (O-28) is neither accepted nor built.
- **2026-12-25 (f)** — Sign-in and recovery no longer tell whether an account exists (crypto §10, T-17). Before, a malformed account signature got
  `400` for a real account and `401` for an unknown one, and the signature check was skipped for unknown accounts. Now both signatures are read first
  and always verified (stand-in key). 14 new Worker tests; median difference on a local Worker 57 → 15 µs (login), 43 → 13 µs (recovery).
  Deployed to the live API the same day at the owner's request and checked there with an unknown account (malformed signature: `401` before, `400` after).
- **2026-12-25 (e)** — Post-quantum proposal written at the owner's request: ADR 0029 and the suite 2 draft (hybrid Ed25519 + ML-DSA-65,
  256-bit Secret Key), backed by a throwaway prototype (Rust signs, `workerd` verifies). Not accepted, not built (O-30). Landing page: a section
  for one-time codes and a list of every feature.
- **2026-12-25 (d)** — Web landing page (owner request; `docs/ux/screens.md` §3.1): a browser without an account now gets the product page
  with sign-in, setup code and recovery in its first view; a browser with a vault still goes straight to the lock screen. Own art and
  tokens, light and dark, no third-party request. Owner: check the look and the wording.

- **2026-12-25 (c)** — Deployed to Cloudflare (owner request): D1 (APAC), `urkey-api` and `urkey-app` on custom domains, `scripts/deploy.sh`
  with the private settings in `deploy.env` (the repository is public). Checked live with a throwaway user, removed afterwards: health,
  headers, CORS, no sign-up without a code, wrong/reused/other-email codes refused, create, second-device sign-in, sync. This was also
  the first real run of `urkey-admin --cloudflare` (O-28). The live web app
  passes in Chromium (service worker, offline). Found and fixed there: Cloudflare injected its Web Analytics script into the page (the CSP
  blocked it); `no-transform` on the page stops it, and the live page is now byte-identical to the build.
- **2026-12-25 (b)** — Signed Mac build with the owner's free Apple team: hosted Keychain, App Group and Touch ID item tests pass, UI test
  create/lock/unlock passes, the Release app starts; the iOS simulator build is unaffected. Bundle id `dev.urkey.app.personal` for it.
- **2026-12-25** — Alpha preparation (owner goal). **SSH pre-approved applications** built (ADR 0028 proposed, R-SSH-8, O-29);
  the agent's forwarded flag is now sticky (a remote host could clear it with a second `session-bind`). **Mac crash fixed:** it was
  not the editor or the icon but an `.accessibilityLabel` on the selectable website text of the item view, which recursed whenever
  an accessibility client read it. The Mac editor's icon control is off for the alpha (owner). Signing out clears the SSH settings; Apple
  apps refuse plain `http` to other machines. Version 0.1.0. Dependencies: `serde_json`, `curve25519-dalek`, `sha2`, `ecdsa`, `ws`
  updated for advisories or yanked versions; left: 4 dev-only advisories through eslint (`cross-spawn`, `minimatch`). Mac UI tests
  no longer trip over the input-source indicator (Vietnamese keyboard). Test results: `scripts/dev.sh check` green (incl. 15 Playwright
  tests); `apple.sh test` (release, 499 tests), `e2e` and `ios` pass; Mac UI tests 11 pass, 2 skipped (demo sign-in and setup code need
  a prepared server; the latter was run on 2026-11-29); 7 iPhone UI tests pass; the Release Mac app builds (ad-hoc signed, not run). Two UI
  test helpers were fixed on the way (off-screen simulator keyboard, second icon request). Release Rust builds work on this Mac again.

- **2026-11-29 (f)** — Setup-code flow checked on devices: iOS simulator by hand (welcome without sign-up, wrong code refused, real code creates the account); macOS UI test `SetupCodeUITests` (needs `URKEY_UITEST_SETUP_API` + `URKEY_UITEST_SETUP_CODE` from a server in setup_code mode; skips otherwise) passed, `CreateLockUnlockUITests` still passes on an open server; Mac offscreen render `02b-create-setup-code` added.
- **2026-11-29 (e)** — Built ADR 0027 §4 (owner: "build it now"): migration 0002 `invitations`, `ACCOUNT_CREATION` (`setup_code` default/fail-closed, `open` only in local/test config), setup-code check before payload parsing with one atomic claim, `account_creation` in `/v1/health`; `urkey-admin` (`user add|reissue|cancel|list`) via the self-host admin Unix socket or `cf d1 query --cloudflare`; setup-code sign-up path in web, macOS, iOS and `urk account create` (`--setup-code`, `URKEY_SETUP_CODE`, hidden prompt); CLI server check now compares the parsed host. Tests: Worker 41, web 33, Apple package + iOS hosted, CLI; self-host + CLI checked end to end with a real code. Docs: api.md, data-model, selfhost, deploy, threat model M-1.
- **2026-11-29 (d)** — ADR 0027 §4 redesigned (owner decision): no sign-up on any UrKey server; the administrator invites users with per-email one-time setup codes (`urkey-admin`, `invitations` table, `ACCOUNT_CREATION=setup_code`, `open` only for local tests); keys still made on the device. R-STO-1…4 and roadmap S1 updated; hosted SaaS deferred to its own ADR. Docs only.
- **2026-11-29 (c)** — ADR 0027 redesigned at the owner's request from "registration gate" to **vault storage options** (server with the gate, synced folder, this device only; moving between them): `docs/requirements/v1.2.md` and `docs/architecture/folder-sync.md` drafted (write-once files, heads with deterministic winner, no new crypto), roadmap V1.2 stages S0–S4. Docs only; O-28 updated.
- **2026-11-29 (b)** — Backend authentication review (owner request): per-request auth (challenge + Ed25519 login bound to `API_ORIGIN`, hashed bearer sessions, step-up, account-scoped queries) holds; gap: open registration. ADR 0027 (registration gate) drafted as Proposed (O-28), with the CLI `http://localhost` prefix check and Apple `http` acceptance noted as follow-ups. Docs only; nothing built.
- **2026-11-29 (a)** — Mac item view and editor restyled (owner request; `native-ui-refresh.md` "Item view and editor on the Mac"): cards of accent-labelled rows (`MacItemChrome.swift`), 60 pt tile + large title, estimated strength ring only for a revealed password (`PasswordStrength`), host-emphasised website, notes card, tag chips, "Last edited / Added" footer (`ItemDetail.createdAt/updatedAt`), editor with filled title field, password eye + wand, "Add more" disclosure for the one-time password, tags editing (`ItemEditorModel.addTag/removeTag`, vault-core limits); SSH and note types share the chrome; iPhone keeps its Form. UI test change: the TOTP editor test opens `editor.addMore` first. Owner: check the look (shots 08 to 13e).
- **2026-11-28 (w)** — Copy countdown Live Activity for the iPhone (owner request, `docs/ux/live-activity.md`): `CopyCountdownPresenting` in UrkeyAppModel (no-op default), one copy path `AppModel.copySecret`, `ClipboardService.onFinished`, `clearCopiedNow`; iOS presenter + `UrkeyLiveActivity` WidgetKit extension (kind only, no names), `ClearCopiedIntent`; model + hosted tests; verified on an iPhone 17 simulator (compact island, lock-screen banner, Clear now); the expanded island and a real device are the owner's (manual §8).
- **2026-11-28 (v)** — Clipboard clear time 90 s -> 30 s everywhere native (owner decision, O-27): one constant `ClipboardService.clearDelay` used by the service and the iOS pasteboard expiry, CLI `CLEAR_AFTER_SECS`, R-ITEM-7 change log, docs and tests updated.
- **2026-11-28 (u)** — Icons, second owner follow-up: letter tile (first letter of the title on a stable palette tint, display only) for logins without an icon; the automatic fetch now runs in the editor 3 s after the website stops changing (in-memory until Save, injectable clock, stale results dropped) and the post-save background fetch is removed. ADR 0026 updated (privacy consequence stated), model/UI tests, docs.
- **2026-11-28 (t)** — Icons, owner follow-up (ADR 0026 updated, still proposed): the editor header tile is the icon menu (fetch/refresh, collection of 24 built-in icons, choose image, remove; Section removed), one automatic fetch after a new login with a website is first saved (background, never blocks Save, setting `settings.icons.auto`), `icon.id` validated in Rust. Model, app-hosted and UI tests updated.
- **2026-11-28 (s)** — Item icons (owner request; ADR 0026 proposed, O-26): optional `icon` in the item body (validated in vault-core, `icon_png` in list summaries and detail), `IconFetcher`/`IconNormalizer` in UrkeyKit (hardened GETs, caps, redirect guard, 64 px metadata-free PNG ≤ 24 KiB), editor Icon section (Fetch icon / Choose image… / Remove) and icons in rows, detail header, search and the menu bar popover. Rust and Swift unit tests, one macOS and one iOS UI test (local server). Real-site fetch is manual (manual §11). Deviation: a multi-image `.ico` is accepted (its largest image is used); animated formats are refused.
- **2026-11-28 (r)** — Login editor can add a one-time password (was missing; screens §3.9): paste an otpauth link or base32 secret, QR image from file/clipboard/drop on the Mac, camera scan + Photos + paste on iOS (Vision/AVFoundation, all on-device), live code preview, Advanced settings, Remove. Model + QR decoder unit tests, one macOS and one iOS UI test pass. The real camera is untested: owner checks it on a device (manual-test §8).
- **2026-11-28 (q)** — Fake demo account seeder: `scripts/dev.sh seed` (API on :8787) / `scripts/apple.sh seed --debug` (own Worker, or `URKEY_SEED_API`) runs `SeedTests.swift` and writes sign-in details + 13 fake items (logins, notes, 3 SSH keys) to git-ignored `target/test-account.txt`. Documented in manual-test.md. Not committed to hand-test in the UI yet.
- **2026-11-28 (p)** — State illustrations: the owner's catalog (10 full-screen + 9 spot) is cut by `scripts/brand/illustrations.sh --catalog` into 19 `Illustration*` sets (also in the AutoFill extension catalog where used) and wired per `brand.md` §5.1 (offline/update popover on the sync indicator, revoked, kit, all clear, conflict, throttle notice, search start, AutoFill empty, select item, spot states, type-category empties); `Illustration.swift` moved to `Shared/`. Mac render test now 66 images. Owner: check the look (esp. dark appearance).

- **2026-11-28 (o)** — Unlock attempt throttling (owner request; ADR 0025 proposed, threat model T-31, manual §10): `UnlockThrottle` + `ThrottleStore` (file/in-memory) in UrkeyKit, wired into `VaultSession.unlock`/`verifyPassword` (reauthenticate, enable biometric, key changes) and `AutoFillSession.unlock` (refused before Argon2id); `ThrottleCountdown` in LockModel, PasswordConfirmModel and AutoFillModel; countdown UI and disabled fields on the lock screen, password sheet and AutoFill sheet. Follow-ups: web app and CLI are not covered; the other Settings password sheets show the static wait message (no live countdown). Owner: O-25.
- **2026-11-28 (n)** — macOS menu bar extra (`docs/ux/menu-bar-quick-access.md`, owner request): `MenuBarExtra` (window style,
  template glyph `MenuBarGlyph`), on by default; locked prompt with Touch ID through `LockModel`, search over login
  summaries, per-row copy username / password / one-time code (reveal on demand, `ClipboardService`, dropped at once),
  Open in UrKey (single open-item slot), Open Website (http/https only), footer Lock / Open / Settings / Quit; cleared on
  lock and 30 s after losing focus; the app stays running when the window closes while the item is shown. Settings ›
  General › Menu bar: switch, optional Carbon hotkey (off; ⌃⌥Space or ⌘⇧\), Open at login (`SMAppService`, off).
  `MenuBarModel` + 25 tests in `UrkeyAppModel`. Owner: manual §7 "Menu bar" rows (glyph in light/dark menu bar, hotkey,
  login item). The shortcut opens the popover by clicking the status item (no `MenuBarExtra` open API). `scripts/apple.sh uitest` could not be run this session (XCUITest hung even for an untouched test); rerun it, incl. the new `MenuBarUITests` (it skips if the status item is unreachable).

- **2026-11-28 (m)** — Native UI refresh U7 to U9 (`docs/ux/native-ui-refresh.md` §10): macOS chrome (fixed window title and
  subtitle, sidebar without the gear and with a bottom sync bar, three toolbar glass groups, menu-bar commands for every
  action, SSH panel material), AutoFill sheet as a navigation stack with a grouped unlock form, Attention as a detented sheet
  without fixed heights, `Wordmark` Dynamic Type, `SshImportView` form, `Theme.text*` migration; `screens.md`,
  `design-principles.md`, `brand.md` updated. Owner to verify on a Mac/device: system glass, toolbar overflow at 520 pt,
  ⌘F vs the system Find item, the AutoFill sheet (U7 to U9 notes in §10).
- **2026-11-28 (i)** — N5 built (Opus design + review, Sonnet agents): N5.1 kind 0x08 + vectors, N5.2 policy/sessions,
  review fixes (checked unwrap, ADR 0024 proposal), N5.3/N5.4 FFI + storage, N5.5/N5.6 service + models, N5.7/N5.8 screens +
  extension + real-Worker e2e, N5.9 docs. Rust, package tests (226+124), lint, `ios --debug`, `e2e` (3), `uitest --ios` (4)
  pass. **macOS `uitest --debug` (5 tests incl. `BiometricUITests`) now passes** after
  restarting the stale `testmanagerd` (`pkill testmanagerd`): the XCTest host had hung at start-up for hours; the
  one failure was a stale toolbar reference in the new test (fixed).
- **2026-11-28 (h)** — N4 done (Sonnet agents, Opus design + security review): N4.1 multiplatform target, N4.2 iOS adapters,
  N4.3 iOS screens (3 iOS UI tests), N4.4 Rust domain matching, N4.5 AutoFill extension, N4.6 Quick fill, review fixes
  (unlock-then-close gap, memory guard from the account's Argon2 params, Quick fill check, host display), N4.7 docs.
  Rust and package tests, lint, `ios --debug`, `uitest --ios` green. **Not re-run after the review fixes: macOS
  `uitest --debug`** (the Mac screen was locked, runner could not start): run it when unlocked (4 tests). One
  UrkeyKit test failed once, then passed 6 more runs (suspected flake under parallel builds; not identified).
- **2026-11-28 (g)** — N4 design written (Opus agent): `docs/architecture/ios-app.md`; proceeding on its defaults.
- **2026-11-28 (f)** — Unlocked Mac: the 3 UI tests pass with the brand. N3.4 built: prompt panel, Touch ID, Settings ›
  SSH, app-model wiring (`SSHAgentSettingsModel`), `SSHAgentUITests` (prompt Deny/Allow, lock with a pending request);
  4 UI tests, `apple.sh test --debug` and Rust green. Q-N3-4 verified (sandboxed app binds, unsandboxed client connects;
  the sandboxed UI-test runner cannot, so its entitlements file turns the sandbox off). Socket moved to
  `Library/urkey-agent.sock` (path length). **N3 done.** Open: O-21/O-22 (owner checks).
- **2026-11-28 (e)** — N3.3 built: `SSHConfirmPolicy`, `FileSSHSettingsStore`, `SSHAgentHost`, app socket path; 14 new
  tests, `apple.sh test --debug` green on macOS + iOS sim. Fixed a lost-wakeup race in `ManualClock` found by a flaky
  hang (cancel before register).
- **2026-11-28 (d)** — N3.2 built: `Core::agent_keys`, `apple-ffi` `AgentHost`/`SshConfirmer`, lock clears the agent;
  Rust tests, clippy and `apple.sh test --debug` (macOS + iOS sim, incl. a Swift test signing through the socket) green.
  Added the "Waiting for the unlocked Mac" list.
- **2026-11-28 (c)** — N3 design approved; N3.1 built: `Confirm`/`SignRequest`/`PeerInfo`/`SessionBind`, session-bind
  parsing, host-fed agent that refuses client add/remove, per-connection peer pid; 9 tests, clippy, `cli_e2e.sh` green.
  The Mac was locked, so no UI tests; the release-build toolchain issue is unchanged.
- **2026-11-28 (b)** — N3 design only (no code): `docs/architecture/ssh-confirm.md` (Confirm trait, vault-fed app
  agent, callback interface, policy and grants, prompt, tests, 4 tasks, 4 questions). Written while the Mac was locked.
- **2026-11-28 (a)** — Brand: the owner's UrKey logo sheet → `docs/ux/brand.md` (name rule, icons, palette),
  "UrKey" naming rule in `CLAUDE.md`; new palette in web `tokens.css` (contrast test green) and macOS `Theme.swift`;
  brand mark + two-tone wordmark in onboarding, lock, sidebar and About; macOS AppIcon/BrandMark and web favicons from
  `scripts/brand/icons.sh`; every user-visible "urkey" → "UrKey" (web, macOS, CLI). Web lint/typecheck/tests/build,
  CLI tests and all Swift suites (macOS + iOS sim, debug profile) pass; app builds with name and icon. UI tests not run
  (screen locked); release Rust build blocked by the toolchain issue above. Stopped at: owner visual check (O-21).
- **2026-11-27 (z)** — N2 task 10: the vault screens and Settings (see the design doc, task 10), three UI tests
  (create/lock/unlock, the full vault flow, idle auto-lock) all passing against a local Worker, CI macOS job builds the app
  (UI tests on request), docs (overview §3.1, data-model §4.3, manual checklist §7). A render test shows every screen
  (38 images, light and dark). **Bugs found by looking at / driving the real app:** an empty generator popover (an
  optional `@State` set in the same action); three UI-test lookups that matched the wrong element (Edit-menu Delete,
  Touch Bar Delete, selectable text). **Privacy note:** `XCUIElement.screenshot()` captured another app's window once; I
  deleted those images and the tests no longer take screenshots. N2 complete.
- **2026-11-27 (y)** — Owner enabled macOS Developer Mode (`sudo DevToolsSecurity -enable`); `scripts/apple.sh uitest` now
  runs the UI test for real and it passes. The script shows each test's result (a quiet run could not tell a skipped test from a
  passed one). Task 9 criterion met.
- **2026-11-27 (x)** — N2 task 9: `Urkey.xcodeproj` (hand-written, `objectVersion 77`, folder-synchronized groups; targets
  Urkey / UrkeyTests / UrkeyUITests; local package UrkeyKit), `Config/` (Base.xcconfig, entitlements, Info.plist with ATS for
  localhost, `Local.xcconfig.example` for a team id), SwiftUI shell (`Theme` from the web tokens, welcome, create, sign-in,
  recovery, Emergency Kit, lock, revoked, placeholder unlocked, ⌘L in a Vault menu, quit locks) on `AppModel`, DEBUG-only
  test mode. Debug and Release build ad-hoc signed; the Release binary has no test-mode switch. App-hosted Keychain tests: 2
  skip (need a team id), 2 pass (plain `-34018` error; the debug legacy-keychain fallback really writes/replaces/deletes
  in the login keychain from the sandboxed app and leaves nothing). Screens verified visually via an offscreen render test
  (16 PNGs). **UI test:** after the owner enabled macOS Developer Mode it ran and passes (create, kit, ⌘L, wrong password refused, unlock; 17 s, real Worker). Renamed `UrkeyKit.Environment` to `UrkeyEnvironment` (clash with
  SwiftUI). **Finding:** the Playwright web e2e (`vault.spec.ts`) leaves `dev.urkey` Keychain items for its temp CLI profile
  on macOS; I removed the 6 items my runs left, the spec itself still needs a cleanup (`urk forget`).
- **2026-11-27 (w)** — N2 task 8: `UrkeyAppModel` target (Observation only, no SwiftUI): `AppModel` (phases, sync state,
  60 s / 2 s-debounced sync, lock at once then wipe, revoked, sign-out, auto-lock wiring) and view models (onboarding with
  create / sign-in / recovery, kit, lock, vault list with filter/search/sort, item detail with 30 s re-hide and clipboard
  copy, editor, generator, conflicts, settings with the four key changes, devices). A protocol layer in UrkeyKit
  (`VaultSessionProviding`, `VaultData`, `AccountProviding`, `VaultTools`) lets the tests use plain fakes and keeps the
  models portable. 51 tests cover every §5.2 transition and the security properties; 6 mutation checks (copy keeps the
  value, password field kept, detail not re-hidden on lock, clipboard not cleared on lock, late sync answer applied after a
  lock, vault model kept on lock) each fail the intended test. macOS 170 tests (8 repeats), iOS simulator passes
  (`apple.sh` now uses the `UrkeyKit-Package` scheme so it includes the new target), real-Worker e2e still passes. No UI yet.
- **2026-11-27 (v)** — N2 task 7: `AutoLock` (idle polled on the injected clock against a threshold; sleep, screen lock and
  user switch always lock; one lock per `start()`), `LockEventSource`/`IdleSource` protocols with macOS adapters
  (`CGEventSource` system-wide idle, `NSWorkspace` + distributed notifications) and no-op iOS stubs, `ClipboardService`
  (concealed copy, clears after 30 s only if nothing else wrote since, never keeps or reads the value),
  `NSPasteboardAdapter` (`org.nspasteboard.ConcealedType`). 117 tests pass on macOS (8 repeats) and the iOS simulator; the
  adapters are tested on private named pasteboards / the per-process workspace center. 5 mutation checks (clear even if
  another app copied; `>=` vs `>`; keep watching after a lock; timer clears unconditionally) all fail their tests.
  Renamed the pasteboard protocol to `SystemPasteboard` (name clash with a system type). Not verified here: the real
  clipboard-manager behaviour (R-MAC-5 manual check) and real sleep / screen-lock events.
- **2026-11-27 (u)** — N2 task 6: `SyncEngine` (pull/push cycle, 410 resync, coalescing, lock-epoch checks), `VaultSession`
  sync/outcomes, keyset-change unlock onto a new vault key (persistence stays suspended until finished), step-up helper with
  lost-answer resolution, the four key changes, devices (list/rename/revoke), re-register (N-2), export/restore, new Secret
  Key entry. 100 unit tests + 2 real-Worker e2e scenarios pass (e2e run 3 times). **The real Worker caught a bug the fake
  could not:** a new device was told it needed a rotated Secret Key because it replayed old rotation events; fixed with a
  rule keyed to the device's own `device_enrolled` event (design §4.6). **Mutation checks:** my first "lock during a cycle"
  test passed even with the engine's lock check removed (the core refuses locked calls anyway); reworked around `beginResync`
  (which the core allows when locked) so it now fails without the check. `CoreActor.lock()` no longer re-enables saving
  during a pending keyset change.
- **2026-11-27 (t)** — N2 task 5: `AccountService` (create, sign in, recovery via `RecoveryAttempt`), `VaultSession`
  (open/unlock/lock, kit confirmation, refresh account, sign-out, revocation handling + offline export of unsynced
  changes), `CoreActor` account methods, `EmergencyKit` (unprintable), `Environment` now carries secrets/vault/transport.
  Unit tests (81) use a fake Worker that keeps real envelopes and verifies the device signature of creation; and
  `scripts/apple.sh e2e` runs the same flows against the **real** `cf dev` Worker (real Ed25519 verification, fresh D1):
  create, refresh, 2nd device sign-in, wrong password / unknown email, recovery, revocation, sign-out: passes. Fixed along
  the way: sign-in 401 mapping never triggered (raw `APIError` vs mapped error); an `EXIT` trap that used a `local`
  variable aborted under `set -u` and left the Worker running. Revoking a device from another device needs step-up: task 6.
- **2026-11-27 (s)** — N2 task 4: `HTTPTransport` (+ `URLSessionTransport`: ephemeral, no cache/cookies/credentials,
  `FakeTransport`), `APIClient` (headers, origin validation, `APIError` with status + code only; challenge/refresh/logout),
  `SessionManager` (token in memory, refresh 60 s before expiry with one shared refresh, one retry on 401, revoked /
  unknown-device / update-required events, `drop()` on lock, a refresh finishing after a lock is discarded, best-effort
  logout). 63 tests pass on macOS (8 repeats, no flakiness) and the iOS simulator. Found and fixed: `URL(string:)`
  accepted `"not a url"`, so origins are now checked for http/https + host. Owner asked to keep shared code behind
  platform-neutral abstractions for future Linux/Windows clients (design §1.1a, memory).
- **2026-11-27 (r)** — N2 task 3: `SecretStore` (+ `InMemory`, `KeychainSecretStore` with the §2.2 attributes and a
  debug-only legacy fallback), `DeviceIdentity` (CSPRNG seed, CryptoKit Ed25519), `DeviceSigner` (signs only the four
  device labels, refuses step-up; RFC 8032 key vector), `Profile`, `FileVaultStore` (atomic, 0700/0600, versioned),
  `VaultContainer`. 37 tests pass on macOS and the iOS simulator. **Found:** a package test bundle has no keychain
  entitlement (-34018) on macOS *and* the simulator, so the 3 Keychain attribute tests are skipped there (probe-gated);
  R-MAC-2 evidence now needs the app-hosted test target (task 9). Fixed a real bug the probe exposed: a failing legacy
  retry leaked the raw error instead of a mapped `UrkeyError`.
- **2026-11-27 (q)** — N2 task 2: `apps/apple/UrkeyKit` (Swift 6 strict concurrency, no warnings): `SecretBytes` (wiped in
  `deinit`, no printable content), `B64URL`, `JSONValue`, `ManualClock`, `Environment`, `UrkeyError`, Core models decoded
  from real-Core JSON, `CoreActor` (own `DispatchSerialQueue`, saves sync state after each mutation, `lockEpoch`),
  `VaultStore`/`InMemoryVaultStore`. 17 tests pass on macOS and the iOS simulator; `scripts/apple.sh lint` bans
  print-like calls (proved against a planted `print`). Owner asked for no UI before task 9: kept the design's order.
- **2026-11-27 (p)** — Owner approved the N2 design (O-19) with its defaults. Task 1 done: every secret input of
  `apple-ffi` is `Vec<u8>` (`Data`), account creation and sign-in return the Secret Key as bytes in typed records;
  Rust (4) and Swift (5) tests pass, Swift on macOS + iOS simulator; `cargo deny` ok. R-MAC-2 evidence noted in `v1.1.md`.
- **2026-11-27 (o)** — N1 finished and committed (10 local commits). N2 design written by an Opus subagent:
  `docs/architecture/native-apps.md` (UrkeyKit + UrkeyAppModel, CoreActor, CryptoKit device key, Keychain items, plain-file
  persistence, all flows, test plan, 10 tasks). Found: `apple-ffi` passes secrets as `String` (task 1 fixes). Waiting on O-19.
- **2026-11-27 (n)** — N1 part 2 started: `crates/apple-ffi` (UniFFI 0.33.0, MPL-2.0 exception for the uniffi crates in
  `deny.toml`, owner decision), `scripts/apple.sh build|test` (xcframework for macOS/iOS/simulator + Swift bindings; uses
  `DEVELOPER_DIR` if `xcode-select` points at the CLT), Swift package `apps/apple/UrkeyCore` with 4 tests (Secret Key
  vectors, RFC 6238, create/write/reveal/lock) passing on macOS. Then also verified: the 4 tests pass
  on the iOS simulator (`scripts/dev.sh apple` / `scripts/apple.sh test`), full `scripts/dev.sh check` green with the new
  crate (15 Playwright tests), macOS CI job now runs clippy/tests for `apple-ffi` and the Swift tests (not yet run on
  GitHub: the runner needs an Xcode with the 26 SDKs), CLAUDE.md updated. N1 done; next is N2 (macOS app).
- **2026-11-27 (m)** — Playwright Chromium installed on the Mac; all 15 browser tests pass on the refactor. At the owner's
  request CI now runs only on demand (manual dispatch, `[ci]` in the commit message, or a `ci` PR label); concurrency
  moved to the jobs so skipped runs cancel nothing. The fuzz workflow is manual-only too (no nightly schedule); the
  P1 gate still needs one 10-min run of it (`gh workflow run fuzz.yml`).
- **2026-11-27 (l)** — N1 part 1: new `crates/client-core` (the `Core` session moved out of `wasm-bindings`
  unchanged apart from a typed `CoreError` and integer arguments); `wasm-bindings` is a thin wrapper with an identical
  JS API (checked by diffing the generated `.d.ts`). macOS CI job now tests `client-core`. After installing Playwright's Chromium, all 15 Playwright tests
  pass on the Mac (incl. canary and production). One unexplained `cli_e2e.sh` failure: ~1,200 `/v1/auth/challenge` requests from 127.0.0.1 in
  one minute (16:24) made `device revoke` hit the 60/min limit; it did not recur in the next two runs, and the CLI
  does not depend on `client-core`. Watch for it.
- **2026-11-27 (k)** — Owner approved the V1.1 requirements and ADRs 0019–0023 (O-16), including the crypto spec
  amendment: kind 0x08, §5.2 context, §4.4 `BUK`, new §8.4; threat model T-29. Layout docs now name `apps/apple`.
- **2026-11-27 (j)** — First session on the owner's Mac. Ran `cli_e2e.sh` on macOS: all checks pass after two
  script fixes (BSD `stat`; the script now removes its test-only `dev.urkey` Keychain entries). O-6 mostly done.
  Owner started V1.1: phase section of `CLAUDE.md` updated at their request (O-11 closed); wrote
  `docs/requirements/v1.1.md`, ADRs 0019–0023 (Proposed) and the roadmap V1.1 stages. Stopped at: owner review (O-16)
  and Xcode install (O-17); no native code.
- **2026-11-27 (i)** — Wrap-up: everything pushed, CI green (run 30). Added the handoff for the macOS/iOS session at the top of
  "Resume here". Nothing native is built yet; `CLAUDE.md`'s phase section is still P2–P7 (O-11).
- **2026-11-27 (h)** — Fixed N-2: a web device the restored server does not know can sign in again without losing its local
  data (banner, `Core::prepare_relogin`, then the O-14 resync). Browser test `reregister.spec.ts` plus a component test. N-1 remains (O-15).

- **2026-11-27 (g)** — Owner accepted M-1 and decided O-14 as proposed. Implemented "accept the server's data and
  resync" (sync-core, WASM, web button + permanent Settings › Backup button, `urk sync --resync`): the device's own
  newer content is put back, items only it had are recreated under their old ids, and conflicting content is kept as a copy. Found N-1:
  a rollback is not always detected (now O-15). Tests: 3 new sync simulations, `selfhost_restore.sh`.

- **2026-11-27 (f)** — Self-hosting with Docker Compose (ADR 0018).
  - Setup: `compose.yaml`; Caddy plus the Worker in workerd via Miniflare, D1 in a volume; dev tooling off, API reachable only via Caddy.
  - Tested here: image build, all 14 browser tests against the stack, restart persistence, backup/restore.
  - Fixed the declared Node range: `cf` needs ^22.23/^24.22/^26.12.
  - Found a sync gap (O-14): "resume syncing" can't clear a real rollback.

- **2026-11-27 (e)** — Fixed review L-1 (WASM secret arguments wiped; the new Secret Key returned as wipeable
  bytes; the extra WebCrypto copy wiped; new e2e test for Secret Key rotation) and L-2 (CLI session token in
  the secret store / Keychain). M-1 and M-2 left for the owner.

- **2026-11-27 (d)** — Zero-knowledge self-review: the core property holds (no critical or high findings);
  2 medium and 2 low findings written up for the owner (O-13). It does not replace the independent review (O-9).

- **2026-11-27 (c)** — Owner decisions: O-1 and O-10 approved; O-2: secret types get no `Debug` at all.
  Removed every `Debug` (manual and derived) from secret-holding types in crypto-core, vault-core,
  sync-core and ssh-agent, fixed the tests that relied on it, and added the `assert_not_debug!` compile-time guard.
  Also removed the product-brief 1Password wording at the owner's request (one-time exception).

- **2026-11-27 (b)** — R-SEC-1 canary test (Playwright); R-ITEM-7 `urk item copy` with clearing after 90 s;
  R-REC-3: found and fixed a lost-response gap in all key changes (the client could discard a
  committed Recovery Key or Secret Key). Unclear outcomes are now confirmed by re-reading the account, which
  now returns the public `rauth_pk`; there is a fault-injection test.

- **2026-11-27** — The owner ran `scripts/dev.sh setup` and `dev` successfully (web app + CLI);
  features not yet checked. Fixed the declared Node range (jsdom needs 22.22.2+/24.15+; `.nvmrc`,
  plus a version check in dev.sh). Added `docs/operations/manual-test.md`. CI green on both jobs.

- **2026-11-26 (c)** — Added `scripts/dev.sh` (local setup/dev/preview/test/e2e/check/cli).
  Fixed the Playwright hang after the last test: `cf dev` runs its server in a new session,
  so Playwright's SIGKILL left it orphaned; the web servers are now stopped with SIGTERM. Fixed
  agent socket paths on macOS. CI reduced to 2 jobs; the Linux job runs `scripts/dev.sh check`.
  Before this change, the CI run for `f7240d3` passed every job except the hanging browser step.

- **2026-11-26 (b)** — Owner directive "finish all remaining phases".
  - Built: `vault-core`, `sync-core`, the Worker API, the SSH agent, the `urk` CLI,
    `wasm-bindings` and the full web app.
  - P7: strict CSP + Trusted Types, pinned service worker, reproducible release hash, and
    encrypted export/restore (ADR 0017).
  - CI gained e2e and macOS jobs plus deploy dry runs. Added README and a deployment runbook,
    and refreshed the roadmap and threat model.
  - Stopped at: owner items O-1…O-12; nothing deployed.
- **2026-11-26 (a)** — Brief reviewed and adjusted; all design docs and ADRs written; P0
  scaffolding and CI; switched Worker tooling to `cf`; CLI renamed `urk`; crypto design
  approved; P1 crypto core with vectors (native, WASM, Python), fuzz targets and benchmarks.
- **2026-11-29 (q)** — Mac and iPhone UI work and fixes: the lock screen password field with eye and Touch ID / Face ID
  icon (no automatic biometric prompt right after a manual Lock; explicit `evaluatePolicy` before the Keychain read);
  Live Activity copy countdown and a 30 s clipboard clear (O-27); site icons (ADR 0026, O-26) now fetched only by
  themselves ~3 s after the website stops changing (no fetch button, owner decision), built-in icon collection, letter
  tiles; demo account seeding (`scripts/dev.sh api|seed`, `apple.sh demo-signin`); Mac item view/editor restyle. The macOS
  crash found then was fixed on 2026-12-25.
