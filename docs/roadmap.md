# Roadmap (v1)

Status: **Draft — awaiting review.**
Every phase ends with a **gate**: its acceptance criteria pass in CI (or are recorded as a manual
check), docs are updated, and the owner signs off. A phase does not start before the previous
gate unless noted. Requirement ids refer to [`requirements/v1.md`](requirements/v1.md).

```mermaid
flowchart LR
  P0[P0 Foundation] --> P1[P1 Crypto core]
  P1 --> P2[P2 Local vault + web UI]
  P1 --> P3[P3 Server, auth, devices]
  P2 --> P4[P4 Sync]
  P3 --> P4
  P4 --> P5[P5 Recovery + rotation]
  P2 --> P6[P6 CLI + SSH agent]
  P4 --> P6
  P5 --> P7[P7 Hardening + release]
  P6 --> P7
  P7 --> M2((Real credentials))
```

P2 and P3 can run in parallel after P1. P6 can start its parsing/agent work after P2 and needs
P4 only for CLI sync.

## P0 — Foundation

**Status: complete (2026-11-26).**

**Deliverables**
- Remaining docs: `security/recovery.md`, `security/devices.md`.
- ADR files 0001–0013 (decision index in `decisions/README.md`).
- Scaffolding with no cryptography: Cargo workspace with empty crates, `rust-toolchain.toml`,
  pnpm workspace, `apps/web` (Vite + React + TS strict, tokens file, empty shell), `cloud/workers/api`
  (Worker with `/v1/health`, D1 migration folder, Workers Vitest integration; managed with the `cf` CLI), `deny.toml`, lint configs.
- CI (GitHub Actions): `cargo fmt --check`, `clippy -D warnings`, `cargo test`, `cargo deny check`,
  WASM build, `pnpm lint/typecheck/test/build`.

**Acceptance**
- Every command in `CLAUDE.md` runs and passes on the skeleton, locally and in CI.
- `cargo deny check` passes with the licence allow-list in `deny.toml`.
- Owner approves `cryptographic-design.md` for implementation (moves `CLAUDE.md` out of the
  design phase). **Done** (2026-11-26).
- CI green on GitHub. **Done** — all four jobs passed on GitHub Actions (runs 1 and 2,
  2026-11-26).

## P1 — Crypto core

**Deliverables:** `crypto-core` implementing crypto design §3–§10: encodings, KDFs, containers,
AEAD, signatures message builders, zeroizing secret types, uniform errors; test vectors in
`tests/fixtures/crypto-v1/`; an independent Python reproduction of the vectors; fuzz targets;
Argon2id benchmark in WASM.

**Acceptance**
- All vector sets in crypto §12 pass natively and in WASM (under Node).
- The independent Python script reproduces every vector byte-for-byte.
- Fuzz targets for container and encoding parsers run 10 min each (`fuzz.yml`, started by hand since 2026-11-27) with no crashes.
- Negative tests: tampered header/AAD/tag/truncation → `DecryptError`; params below floor rejected.
- No secret type implements `Debug`/`Display` (compile-time test); `#![forbid(unsafe_code)]`.
- Benchmark recorded: unlock time on an iPhone PWA and a mid-range laptop; D-10 confirmed or
  adjusted in the crypto spec.
- Review gate part 1: owner (and ideally an external reviewer) reviews the P1 diff against §13.

**Status (2026-11-26)**

| Criterion | State |
|-----------|-------|
| Vectors native + WASM | Done: 6 sets; Rust native and wasm32/Node tests pass |
| Independent Python reproduction | Done: 102/102 checks (same author as the Rust code, see fixtures README) |
| Fuzzing | Targets done, 60 s each locally with no findings; the 10-min `fuzz.yml` job is manual-only and has not run yet |
| Negative tests | Done: every byte flip, truncation, extension, wrong revision, weak params |
| Secret types | No `Debug`, `Display` or `Clone`, enforced by a compile-time guard; `#![forbid(unsafe_code)]`. Owner decision O-2 (2026-11-27): "no `Debug`" is the binding wording |
| Benchmark | Native 153 ms, WASM/Node 228–319 ms. **iPhone PWA: open** (needs a real device) |
| Review gate part 1 | **Open:** owner review of the P1 diff |

## P2 — Local vault and web UI (no server)

**Deliverables:** `vault-core` (item model, validation, unknown-field preservation, TOTP,
generator, SSH key parsing), `wasm-bindings` (worker-hosted, handle-based API), web app with the
design system and all vault screens; local-only account (stored in IndexedDB) for development.

**Acceptance**
- R-ACC-3/4/5, R-ITEM-1…6, R-UX-1…4 pass.
- RFC 6238 vectors; generator uniformity test (χ² on 10⁶ samples).
- Storage inspection test: no plaintext in IndexedDB after creating each item type (R-ITEM-2).
- Canary test: known secrets never appear in console output, DOM attributes, URLs or titles (R-SEC-1).
- UX acceptance in `ux/screens.md` §8 (axe, layouts, keyboard run-through).


**Status (2026-11-26): implemented, gate open.** All vault screens, TOTP, the generator and the
WASM core in a Web Worker. Tests: 29 component tests, Playwright including storage inspection
and axe; the generator χ² test runs on 10⁶ samples; the canary test (`e2e/canary.spec.ts`) covers
R-SEC-1 and P3's request capture. Open: the owner checking layouts on a real phone and tablet.

## P3 — Server, authentication and devices

**Deliverables:** Worker API (prelogin, challenge, create, login, refresh, step-up, account,
devices), D1 migrations (data-model §3), rate limiting, scheduled cleanup; web create-account and
sign-in flows; Emergency Kit.

**Acceptance**
- R-ACC-1/2, R-AUTH-1…3, R-DEV-1/2 pass.
- Request-capture test: no `PW`, `ASK`, `RK`, `VMK`, DEK or plaintext in any request (invariant 1).
- Unknown-email prelogin indistinguishable in shape and timing (± 20 ms median).
- Revoked device: next request → 401; refresh fails.
- Worker verifies the signatures in `signatures.json` fixtures.


**Status (2026-11-26): implemented, gate open.** Worker API with 31 tests in the Workers runtime,
D1 migrations, rate limits, scheduled cleanup, web and CLI sign-in, Emergency Kit. Open: the
timing measurement for unknown-email prelogin (± 20 ms) against a deployed Worker.

## P4 — Sync

**Deliverables:** `sync-core` (outbox, pull/push, conflicts, integrity checks, resync), Worker
sync endpoints with idempotency, web integration, Needs-attention UI.

**Acceptance**
- R-SYNC-1…6 pass.
- Simulation suite (sync.md §11.1): ≥ 10,000 random scenarios with 3 devices, all properties hold.
- Worker concurrency test proves D-15 (parallel pushes never break the feed invariant); otherwise
  the Durable Object fallback is implemented and an ADR records it.
- Integrity tests: swapped, rolled-back and forged records are quarantined (T-4, T-6, T-9).
- Two-browser Playwright test: offline edits on both, reconnect, resolve conflict.


**Status (2026-11-26): implemented, gate open.** `sync-core` with a simulation of 10,000 random
scenarios, Worker idempotency and guarded batches (D-15), Needs-attention UI, two-device browser
test. Open: a dedicated parallel-push stress test on a deployed D1 (`cf dev` serializes requests).

## P5 — Recovery and key rotation

**Deliverables:** recovery flow, master password change, Secret Key rotation, Recovery Key
rotation, VMK rotation, device-removal-then-rotate flow, security events and notices.

**Acceptance**
- R-REC-1…4, R-ACC-6/7, R-DEV-3 pass.
- Item containers byte-identical after password/Secret Key change (invariant 3).
- After VMK rotation no container references the old `vmk_id` (invariant 4); a revoked device's
  old VMK cannot open new items.
- Old Recovery Key fails after rotation and after recovery; no moment where neither works
  (fault-injection test killing the request mid-way).
- Other devices handle each event as in sync.md §8.2.


**Status (2026-11-26): implemented, gate open.** Recovery, password, Secret Key, Recovery Key and
vault key changes, in the web app and the API, with browser tests for the password change, vault key
rotation and recovery that revokes the old device. The fault-injection test (`e2e/fault.spec.ts`)
cuts a Recovery Key replacement at three points; the client now confirms unclear outcomes by
re-reading the account (recovery.md §4.0).

## P6 — CLI and SSH agent (macOS)

**Deliverables:** `urk` CLI (R-SSH-4 commands), SQLite cache, Keychain storage, `ssh-agent`
daemon with launchd plist and setup command, CLI sync.

**Acceptance**
- R-SSH-1…4 pass; agent-protocol crate chosen by ADR.
- `ssh -T` against a local test `sshd` using `SSH_AUTH_SOCK` works for Ed25519 and ECDSA keys;
  works with `git` over SSH.
- After `urk lock` / idle timeout, `ssh-add -l` lists no identities and signing fails.
- Socket permissions 0600 in a 0700 directory; peer-uid check rejects another user (T-18).
- CLI and web interoperate on the same account (create on web, sign on CLI, and vice versa).


**Status (2026-11-26): implemented on Linux, macOS build in CI; gate open.** `urk` CLI, SQLite
cache, the agent with OpenSSH tests (ADR 0016), and `tests/integration/cli_e2e.sh` (real sshd;
web ↔ CLI interop in Playwright). Open, owner only: Keychain and launchd tests on a real Mac
(O-6/O-7), and `git` over SSH on macOS.

## P7 — Hardening and release

**Deliverables:** strict CSP and security headers, separate app/API hosts and deploy tokens,
reproducible web build with published hashes, service-worker bundle pinning, encrypted export
and R2 snapshots, deployment to Cloudflare with `cf deploy` (needs `CLOUDFLARE_API_TOKEN` — requested at this
point), threat-model and docs refresh, external review.

**Acceptance**
- R-SEC-1…5 and R-SEC-10…13 pass.
- Two clean builds produce identical bundle hashes; About screen shows the hash.
- Security review against crypto §13 and threat model §6 done; findings fixed or accepted in writing.
- Restore from an encrypted export into a fresh account works.
- **M1 — controlled personal testing:** deployed, used daily with **test data only** for two weeks
  on two devices plus the CLI, with no data loss.


**Status (2026-11-26): engineering done, release steps waiting on the owner.**
- Done: CSP + Trusted Types with a violation test, separate app and API Workers, a reproducible
  release hash (checked in CI), the About screen, service-worker pinning with an approval
  banner, encrypted export and restore into a fresh account (ADR 0017; CLI and web e2e), CI e2e
  and macOS jobs, `cf deploy --dry-run` for both Workers, the deployment runbook
  (`docs/operations/deploy.md`), and the threat-model refresh (§9a).
- Waiting on the owner: R2 snapshots (Q-5/O-5), deployment (O-8: domain, token, D1, secret),
  the security review (O-9), and M1.

## M2 — Real credentials

Allowed only when: P7 gate passed, the review findings are closed, the brief's definition of
done (§11) holds, and the owner explicitly approves.

## V1.1 — Native macOS and iOS apps (current, owner directive 2026-11-27)

Requirements: `docs/requirements/v1.1.md`. Decisions: ADRs 0019–0023 (accepted by the owner,
2026-11-27). Stages run in order.

- **N0 — Design** ✅: requirements, ADRs and the crypto spec amendment for biometric unlock
  (ADR 0021) written and approved by the owner on 2026-11-27.
- **N1 — Shared core** (ADR 0019): move `Core` from `wasm-bindings` into `client-core` with the
  web tests unchanged and green; add `apple-ffi` (UniFFI), the xcframework build script and a
  Swift package whose tests open the crypto vectors (R-NAT-1…3). Gate: web e2e + canary green,
  `xcodebuild test` green in CI.
- **N2 — macOS app** (ADR 0020): account, unlock, items, sync, devices, settings, clipboard
  (R-MAC-1/2/4/5). Gate: UI tests in CI, owner manual check.
- **N3 — SSH confirmation** (ADR 0023): `Confirm` hook in `ssh-agent`, app-hosted agent
  (R-SSH-5/7). Gate: manual `ssh` allow/deny test on a Mac.
- **N4 — iOS app + AutoFill** (ADRs 0020, 0022): R-IOS-1…4, R-IOS-6. Gate: simulator UI tests;
  device test needs the owner's team id.
- **N5 — Biometric unlock** (ADR 0021; spec amendment approved 2026-11-27): kind 0x08 with
  vectors, macOS Touch ID and iOS Face ID (R-MAC-3, R-IOS-5).
- **N6 — Release**: signing, notarization, TestFlight (owner, R-REL-2).

Needs full Xcode (not only the Command Line Tools) from N1 on.

## V1.2 — Vault storage options (proposed, not approved)

Requirements draft: `docs/requirements/v1.2.md`. Decision: ADR 0027 (proposed). Folder protocol:
`docs/architecture/folder-sync.md` (draft). Starts after V1.1 ships, once the owner accepts.

- **S0 — Design**: owner accepts or changes ADR 0027, the requirements and the folder protocol;
  crypto reviewer confirms "no new cryptography".
- **S1 — Admin-invited users** (R-STO-1…4) — **built 2026-11-29** (owner request): `invitations` table, `urkey-admin`, setup-code check in
  the Worker, setup-code sign-in in the clients. Can be
  pulled forward on its own, since it changes the server only.
- **S2 — `Remote` abstraction + this device only** (R-STO-6, R-STO-12, R-STO-14). "This device only" **built for macOS
  2026-12-25** (owner request, ADR 0027 §7); the abstraction, the CLI and iOS are open.
- **S3 — Synced folder** (R-STO-7…11, R-STO-13): Rust protocol with multi-device tests, CLI, then
  the Apple apps (bookmarks, file coordination, iCloud container with the team id, O-18).
- **S4 — Moving a vault** (R-STO-15…17) and onboarding choice (R-STO-5).

## Post-quantum sign-in (proposed, not approved)

ADR 0029 and `docs/security/cryptographic-design-v2.md` (both drafts, 2026-12-25): hybrid Ed25519 + ML-DSA-65 signatures and a 256-bit
Secret Key. Stages PQ-1…PQ-5 are in the draft §12. Proposed **before M2**, so the independent review covers the final design and no real data
has to be moved.

## After V1.1 (candidates)
Enrollment approval from an existing device (R-DEV-4), recovery delay (D-11), attachments and
more item types, RSA signing (D-7), iOS SSH agent, browser extension.
