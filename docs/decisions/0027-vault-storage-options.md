# 0027. Vault storage options (server, synced folder, this device only)

- Status: **Proposed** (owner to accept). **§4 is built** (owner request "build it now",
  2026-11-29; stage S1): Worker, migration 0002, `urkey-admin`, self-host admin socket, and the
  setup-code path in the web, macOS, iOS and CLI clients. **"This device only" is built for the macOS app**
  (§7, owner request, 2026-12-25). The synced folder (§3) and moving a vault (§5) are not built. Supersedes nothing. Amends `docs/architecture/api.md`
  (`POST /v1/accounts`, `GET /v1/health`) and the D1 schema (`invitations`), closes the accepted
  exception M-1 for outsiders (threat model T-17),
  and adds a sync transport (`docs/architecture/folder-sync.md`, draft).
- Date: 2026-11-29 (first draft "Registration gate" the same day; redesigned at the owner's request)
- Requirements: `docs/requirements/v1.2.md` (draft, R-STO-*). Related: R-ACC-1, R-SEC-1, T-17,
  ADR 0017 (export), ADR 0018 (self-hosting), ADR 0019 (client-core).
- Owner answers that shape this draft (2026-11-29): options are **UrKey server**, **synced folder**
  and **this device only** (no direct Dropbox/Google Drive APIs); the folder option is for the
  **macOS app, the CLI and the iOS app + AutoFill** (not the web app); a vault **can move** between
  options; **design now, build in V1.2**. Later the same day: every server (self-hosted or the
  owner's own Cloudflare) has **no sign-up**; the administrator invites users with **setup codes**
  and the keys are still made on the user's device; a future hosted service gets its own ADR.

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

- `ServerRemote` — the existing HTTP sync (no change to its protocol except setup codes for account creation, §4).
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

### 4. The UrKey server: admin-created users only (setup codes)
Every UrKey server (self-hosted with Docker, or on the owner's own Cloudflare account and domain)
has **no sign-up from the apps**. Only the server's administrator creates users. Because the keys
must still be made on the user's device (the server never learns the password, Secret Key or VMK),
the administrator creates an **invitation**, not the account itself:

1. **Admin command** — `urkey-admin user add <email>` creates an invitation and prints a one-time
   **setup code** once (128-bit random, shown in groups of base32). Also `user list`,
   `user reissue <email>` (a new code replaces an unused one) and `user cancel <email>`.
   - Self-hosting: `docker compose exec api urkey-admin user add <email>`, against the container's
     own D1.
   - Own Cloudflare deployment: run from the owner's machine against the remote D1 through `cf`
     (needs the owner's Cloudflare credentials; never run by Claude unless asked, CLAUDE.md).
2. **Storage** — new D1 table `invitations` (`code_hash` = SHA-256 of the code, primary key;
   normalized `email`; `created_at`; `expires_at`, default 7 days; `used_at`). The code itself is
   never stored, logged or put in a URL; clients do not keep it after use.
3. **First sign-in on the first device** — the app's Sign in screen offers "First time on this
   server? Use a setup code": email, setup code, then a new master password. The device makes the
   keys exactly as account creation does today and shows the Emergency Kit. Later devices use the
   normal Sign in (email, master password, Secret Key).
4. **Server check** — `POST /v1/accounts` requires a top-level `setup_code` next to the signed
   payload (the signature message and test vectors do not change). Right after the rate limit and
   **before** parsing the payload, the Worker looks up an unused, unexpired invitation by the code's
   hash; none → `403 registration_closed`. After the signatures verify, the payload email must equal
   the invitation's email (else the same `403`). The account insert and `used_at` are written in one
   atomic batch guarded by the invitation still being unused, so a code works exactly once.
5. **No enumeration** — without a valid code nobody reaches the email lookup, so `409 email_taken`
   is only possible for someone holding a code. This closes M-1 for outsiders.
6. **Local development** — Worker variable `ACCOUNT_CREATION`: `setup_code` (the default; missing or
   unknown values mean `setup_code`) or `open` (today's behaviour). Only the local and test
   configuration sets `open` (`cf dev`, Vitest, Playwright, `cli_e2e.sh`, `apple.sh e2e/seed`);
   `cloudflare.config.ts` production mode and `selfhost/server.mjs` always use `setup_code`.
   `GET /v1/health` reports `account_creation` so clients show or hide the setup-code path.

A possible future **hosted service** (the owner's backend and storage, free with paid features) is
**not** designed here. It would need public sign-up with email verification, abuse limits, plans
and quotas, and gets its own ADR; the `ACCOUNT_CREATION` switch is the place it would plug in.

The server part is the only one that could ship before V1.2: it changes the server and the sign-in
screens only, and closes the open-registration gap on any deployment.

### 4a. Open codes, limited by the number of accounts (owner request, 2026-12-26)
Next to the per-email invitation, the administrator can make **open codes**, to hand out before knowing the emails:

- `urkey-admin code add [--accounts N] [--count M]` prints M codes, each good for N accounts (default 1, at most 1000). `code list`
  shows each code's id (first 8 hex characters of its hash), its use and the emails that used it; `code cancel <id>` stops it, and
  accounts already made stay.
- An open code has **no end date**: the limit is the number of accounts. Same format, same 128 random bits, only the hash is stored.
- Tables `open_codes` and `open_code_uses` (migration 0003). `invitations` and its rules do not change.
- The use is claimed in the same atomic batch as the account insert, only while fewer than N accounts used the code. A failed
  attempt uses nothing up. Every refusal is the same `403 registration_closed`.
- **Accepted trade-offs:** whoever holds the code can use it, so it goes out privately; a code that is never used stays valid until it is
  cancelled; the email is not verified; and a holder can ask whether emails have an account (`409 email_taken`) until the code is used
  up, within the limit of 10 attempts per hour and IP address (T-17).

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
   keys, so it needs a setup code from that server's administrator (§4).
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

### 7. "This device only" as built on the Mac (2026-12-25, owner request)
Built in the shared core and in the macOS app. The CLI and the iOS app do not offer it yet.

- **Setup.** Welcome › "Keep it on this Mac only" asks for a master password and nothing else: no email, no server.
  The keys are made exactly as for a server account (crypto §7.1), and the same Emergency Kit is shown.
- **No network.** A device-only vault never contacts an UrKey server. The operations that only make sense with one
  (sync, devices, re-registering, the step-up requests) are refused or do nothing. Fetching a site's icon (ADR 0026) is unchanged.
- **The core settles its own edits.** There is no server to accept an edit, so the core moves each one from the outbox
  into the records at once, with the same revision rules (`sync_core::settle_local`, the "none" transport of §2). It refuses
  server pages and never hands out a push request.
- **Recovery.** The recovery envelope, which a server would keep, is stored in the profile file. It is ciphertext under the
  256-bit Recovery Key. "Forgot your password?" opens it on the Mac, keeps every item, and makes a new password, Secret Key
  and Recovery Key.
- **Key changes** (password, Secret Key, Recovery Key) are applied on the Mac. A new Secret Key lives in the Keychain and its
  envelope in a file, and the two cannot be written in one step. So the new envelope is saved **next to** the old one first,
  then the Secret Key, then the old envelope is dropped. After a crash, unlocking tries both, so one always opens.
- **No vault-key change.** It exists to cut off a removed device (R-DEV-3), and there is none. Re-encrypting the only copy
  would add risk for no gain.
- **Never delete the only copy by accident.** "Sign out" becomes "Delete this vault", which has to be typed. "Forgot your
  password?" no longer removes anything. If the saved vault cannot be read, create, sign-in and recovery refuse to start
  instead of replacing its files (this also protects server accounts).
- **Older apps.** The profile of a device-only vault has version 2, so an app that does not know the option refuses it.
- **Backup.** The app asks for an encrypted export (ADR 0017) once there is something to lose, and again when the vault has
  changed and the last export is 30 days old (R-STO-14).
- **Moving** (§5) is not built. Until then: export, then restore the export into the other vault.

## Alternatives considered
- **Direct Dropbox / Google Drive / OneDrive APIs** (OAuth): would also serve the web app, but needs
  an OAuth app per provider, tokens to store and much more code to review. Out of scope by owner
  choice; can be added later as another `Remote`.
- **One mutable vault file** (like many file-based managers): simple, but two offline devices
  produce sync-service conflict copies that must be merged by hand or lose edits (breaks R-SYNC
  "no edit silently lost").
- **A folder with a server-like lock file**: sync services give no atomic locks; a stale lock blocks
  every device.
- **Admin creates the full account on the server** (types the user's master password on the server
  host, Emergency Kit printed there): simplest for the user, but the password and Secret Key pass
  through the server machine and its terminal, which breaks "the server never learns the keys".
  Rejected by the owner (2026-11-29) in favour of setup codes.
- **Invite/closed modes with one shared registration token** (this ADR's first draft): a shared
  token is not tied to a person, and the apps would still show a sign-up path. Replaced by
  per-email setup codes.
- **Cloudflare Access / Turnstile / an email allowlist**: service tokens in binaries, a third-party
  script in the web app, a guessable email.
- **Setup code inside the signed payload**: changes the wire schema and crypto vectors for no gain.

## Consequences
- **Security.** The server option gets safer: only people the administrator invited can create an
  account, codes are single-use, per-email and expire, and M-1 is closed for outsiders. The folder option trades the
  server's enforcement for not needing a server: anyone with write access to the folder (the
  provider, malware holding the user's cloud session) can delete or roll back files and withhold
  changes, but cannot read or forge items or keys. A lost device with folder access and a cached
  VMK keeps reading what it already had and any future item until the vault key is rotated; the
  UI must say so when the user picks the folder option and in the device list. The threat model
  gains an adversary "storage provider or anyone with the folder" and rows for these cases when the
  ADR is accepted.
- **UX.** One extra onboarding choice; on a server, no sign-up screen (a "use a setup code" path on
  Sign in instead) and the administrator hands the code over out of band; a Storage section in Settings; the device list of a folder
  vault is labelled informational, with "Remove" replaced by the rotate-keys guidance.
- **Platforms.** The web app stays server-only (browsers cannot reach iCloud Drive). The iOS app
  syncs the folder in the foreground; the AutoFill extension keeps using the App Group copy. iCloud
  Drive as the default needs the Apple team id (O-18); other File Provider folders are best effort
  (eviction, slow downloads) and the app must handle placeholders.
- **Maintenance.** An `urkey-admin` command for both deployment kinds, an `invitations` D1 migration,
  setup-code paths in four clients; a new transport with its own protocol doc and tests (two simulated devices over a
  shared directory, concurrent edits, partial files, rotation mid-sync), a migration path, Swift file
  coordination, and the setup-code tests. Estimated as the main V1.2 work item.
- **Not in scope.** Provider APIs, several vaults open at once, sharing, the web app on a folder.
