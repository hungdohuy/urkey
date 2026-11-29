# 0027. Vault storage options (server, synced folder, this device only)

- Status: **Proposed** (owner to accept). Supersedes nothing. Amends `docs/architecture/api.md`
  (`POST /v1/accounts`, `GET /v1/health`), narrows the accepted exception M-1 (threat model T-17),
  and adds a sync transport (`docs/architecture/folder-sync.md`, draft).
- Date: 2026-11-29 (first draft "Registration gate" the same day; redesigned at the owner's request)
- Requirements: `docs/requirements/v1.2.md` (draft, R-STO-*). Related: R-ACC-1, R-SEC-1, T-17,
  ADR 0017 (export), ADR 0018 (self-hosting), ADR 0019 (client-core).
- Owner answers that shape this draft (2026-11-29): options are **UrKey server**, **synced folder**
  and **this device only** (no direct Dropbox/Google Drive APIs); the folder option is for the
  **macOS app, the CLI and the iOS app + AutoFill** (not the web app); a vault **can move** between
  options; **design now, build in V1.2**.

## Context
Today every vault lives on an UrKey server: the Worker (or the self-hosted server) orders changes,
refuses stale writes, enforces device revocation, gates key changes with step-up signatures and
writes security events. Two problems:

1. **Anyone can register.** `POST /v1/accounts` accepts any signed request (10 per hour per IP).
   Accounts stay isolated, but a single-user server gives strangers free storage and a session to
   probe the authenticated endpoints, and answers `409 email_taken` (M-1).
2. **The owner wants a choice.** Not everyone wants to run or trust a server. Many people already
   have iCloud Drive, Dropbox or OneDrive syncing a folder between their devices, or want the vault
   on one device only.

The vault's security never depended on the server keeping secrets: everything stored is ciphertext,
opening it needs the master password **and** the 128-bit Secret Key, and every record is
authenticated with AAD that binds account, item, revision and VMK generation (crypto §7.2). A copy
of the folder is no more useful to an attacker than a copy of D1 (AD-2). What a folder cannot give
is the server's **enforcement**: ordering, revocation, step-up and rate limits.

## Decision

### 1. Three storage options, chosen at setup
The onboarding asks "Where should UrKey keep your vault?":

| Option | Sync | Who can write | Clients |
|--------|------|---------------|---------|
| **This device only** | none | this device | macOS app, CLI, iOS app |
| **A synced folder** (iCloud Drive, Dropbox, OneDrive, Syncthing, a NAS share, …) | the folder's own sync service | any device that has the folder and the keys | macOS app, CLI, iOS app (+ AutoFill reads the local copy) |
| **An UrKey server** (hosted or self-hosted) | today's protocol (`sync.md`) | enrolled, non-revoked devices with a session | all, including the web app |

A vault has exactly one storage option at a time. The keys are the same in all three (master
password, Secret Key, Recovery Key, VMK), so the Emergency Kit stays valid when the vault moves.
The kit names where the vault lives (server origin, "synced folder" or "this device only").

### 2. One local store, three transports
`client-core` keeps one local store per vault (as today) and talks to a **`Remote`** trait in
`sync-core` with three implementations (ADR 0019 shape; platform I/O stays injected):

- `ServerRemote` — the existing HTTP sync (no change to its protocol except the gate in §4).
- `FolderRemote` — the folder protocol in `docs/architecture/folder-sync.md`. File I/O is a small
  injected trait (list, read, write-new, rename, delete): `std::fs` for the CLI, a Swift
  implementation with `NSFileCoordinator` and security-scoped bookmarks for the Apple apps. Kept
  platform-neutral so a future Linux or Windows client can supply its own.
- `NoRemote` — nothing to sync; backups come from the encrypted export (ADR 0017).

The SSH agent, the AutoFill extension and Quick fill keep reading the local store only.

### 3. The synced-folder format (summary; full rules in `folder-sync.md`)
- The user picks a folder; UrKey creates `<name>.urkeyvault/` inside it. On Apple devices the
  default is the app's own iCloud Drive container (needs the Apple team id, O-18); "Choose folder…"
  allows any File Provider location. The CLI takes a path.
- **Every file is written once and never changed in place**, so sync services never have to merge
  two edits of the same file (no "conflicted copy" files):
  - `keyset/<keyset_version>-<hash8>.json` — the account's public state: format and version,
    `account_id`, KDF salt and parameters, `vmk_id`, unlock and recovery envelopes, `auth_pk`,
    `rauth_pk` (kept so the vault can later move to a server), and a `reason`
    (`created`, `password_changed`, `secret_key_rotated`, `recovery_used`, `recovery_key_rotated`,
    `vmk_rotated`).
  - `items/<item_id>/<revision>-<hash8>.rec` — one record revision: the existing `dek_wrap`
    (0x03) and `body` (0x04 or tombstone 0x05) containers, unchanged, plus a `supersedes` list of
    the files it replaces (`<hash8>` = start of the file's SHA-256, so names never collide).
  - `devices/<device_id>.json` — name, platform, last seen. **Informational only.**
- A writer writes to a temporary name inside the vault folder and renames it into place.
- **No new cryptography.** The folder holds the same containers, envelopes and public keys the
  server stores today; no new key, KDF use, container kind or AAD context. (The crypto reviewer
  should still confirm this, O-24 style, because the files are now readable by the storage
  provider rather than one operator.)
- **Ordering without a server ("heads").** A record file that no other valid file supersedes is a
  head; normally each item has one. Two devices that edited offline leave two heads; every device
  picks the same winner (highest revision, then an edit over a delete, then smallest hash,
  `folder-sync.md` §4) and shows the other as a conflict on any device, with the existing choices
  (`sync.md` §6). Resolving writes a revision that supersedes both. Superseded files are deleted by
  any device a day after the superseding file appeared.
- **Integrity checks** are the existing pull checks (`sync.md` §7): revisions never decrease, the
  keyset version never decreases, a record that fails authentication is quarantined (after a short
  grace period, since a sync service can expose a file before it is fully downloaded).

### 4. The UrKey server gets a registration gate
Unchanged from the first draft, now one part of the decision:

1. **Mode** — Worker variable `REGISTRATION_MODE`: `open`, `invite` or `closed`. Missing or unknown
   values fail closed.
2. **Account cap** — `MAX_ACCOUNTS` (positive integer, `0` = no cap), enforced atomically in the
   account `INSERT … SELECT … WHERE (SELECT COUNT(*) FROM accounts) < ?`.
3. **Registration token** — Worker secret `REGISTRATION_TOKEN` (≥ 32 characters), sent as a
   top-level `registration_token` field next to the signed payload (the signature message and test
   vectors do not change), compared by SHA-256 in constant time. In `invite` mode a missing or short
   secret fails closed. It is a credential: never logged, never in a URL, not stored by clients.
4. **Uniform refusal** — closed mode, a reached cap and a wrong or missing token all answer
   `403 registration_closed`, checked right after the rate limit and **before** parsing, signature
   checks and the email lookup, so outsiders never see `409 email_taken`.
5. **Discovery** — `GET /v1/health` adds `registration: "open" | "invite" | "closed"`; onboarding
   shows the "Invitation code" field only for `invite`.
6. **Defaults** — Cloudflare production and self-hosting: `invite`, cap `1` (self-hosting writes
   `registration-token` into `$URKEY_DATA` on first start and never prints it). `cf dev`, Vitest,
   Playwright, `cli_e2e.sh` and `apple.sh e2e/seed`: `open`, no cap.

The gate is the only part that could ship before V1.2: it changes the server only and closes the
open-registration gap on any deployment.

### 5. Moving a vault between options
Settings › Storage › "Move vault…" (macOS, iOS) and `urk vault move` (CLI):

1. The device must be unlocked with the master password (not biometric, crypto §8.4 rule for
   step-up operations).
2. It writes a **moved marker** to the old location (`moved.json` in a folder; a security event
   `vault_moved` on a server, which needs a new event kind) naming the kind of the new location,
   then stops writing there. Other devices that see the marker stop syncing and ask the user to
   connect to the new location (they keep their local data and pending edits).
3. It copies the vault: the current keyset, then every live item through the target's normal write
   path, keeping item ids (a new revision is written where the target requires one, e.g. revision 1
   on a server). To a server this is a normal `POST /v1/accounts` with the same `account_id` and
   keys, so it needs an invitation code on a gated server.
4. It switches its own profile to the new location. The old location is left as it is until the
   user deletes it (UrKey never deletes it on its own); edits that reach it after the marker are
   shown as "left behind" on the next device that syncs both.

"This device only" → anything is the same flow without step 2.

### 6. What each option enforces (shown to the user when choosing)

| | Server | Synced folder | This device only |
|-|--------|---------------|------------------|
| Data readable by the storage provider | ciphertext only | ciphertext only | — |
| Remove a lost device | revoke: it is cut off on its next request | **not enforceable**: rotate the vault key and change the master password or Secret Key, and remove the device from the cloud account | — |
| Key changes need | step-up signature | the master password on any device with folder access | the master password |
| Online guessing limits | server rate limits | none needed (no online login; offline guessing still needs the Secret Key) | — |
| Lost or rolled-back data | detected in part (`sync.md` §7) | detected in part (same checks); whole files can vanish unnoticed, like T-28 | lost with the device unless exported |
| Security events on other devices | from the server | derived from keyset changes (`reason`) | — |

## Alternatives considered
- **Direct Dropbox / Google Drive / OneDrive APIs** (OAuth): would also serve the web app, but needs
  an OAuth app per provider, tokens to store and much more code to review. Out of scope by owner
  choice; can be added later as another `Remote`.
- **One mutable vault file** (like many file-based managers): simple, but two offline devices
  produce sync-service conflict copies that must be merged by hand or lose edits (breaks R-SYNC
  "no edit silently lost").
- **A folder with a server-like lock file**: sync services give no atomic locks; a stale lock blocks
  every device.
- **Cloudflare Access / Turnstile / an email allowlist instead of the gate**: see the first draft's
  reasoning (service tokens in binaries, third-party scripts, a guessable email); the token gate
  stays.
- **Token inside the signed payload**: changes the wire schema and crypto vectors for no gain.

## Consequences
- **Security.** The server option gets safer (gate, M-1 narrowed). The folder option trades the
  server's enforcement for not needing a server: anyone with write access to the folder (the
  provider, malware holding the user's cloud session) can delete or roll back files and withhold
  changes, but cannot read or forge items or keys. A lost device with folder access and a cached
  VMK keeps reading what it already had and any future item until the vault key is rotated; the
  UI must say so when the user picks the folder option and in the device list. The threat model
  gains an adversary "storage provider or anyone with the folder" and rows for these cases when the
  ADR is accepted.
- **UX.** One extra onboarding choice; a Storage section in Settings; the device list of a folder
  vault is labelled informational, with "Remove" replaced by the rotate-keys guidance.
- **Platforms.** The web app stays server-only (browsers cannot reach iCloud Drive). The iOS app
  syncs the folder in the foreground; the AutoFill extension keeps using the App Group copy. iCloud
  Drive as the default needs the Apple team id (O-18); other File Provider folders are best effort
  (eviction, slow downloads) and the app must handle placeholders.
- **Maintenance.** A new transport with its own protocol doc and tests (two simulated devices over a
  shared directory, concurrent edits, partial files, rotation mid-sync), a migration path, Swift file
  coordination, and the server gate tests. Estimated as the main V1.2 work item.
- **Not in scope.** Provider APIs, several vaults open at once, sharing, the web app on a folder.
