# Threat Model (v1)

Status: **Draft — awaiting review.**
Related: [`cryptographic-design.md`](cryptographic-design.md), [`../architecture/overview.md`](../architecture/overview.md), [`../requirements/v1.md`](../requirements/v1.md).

## 1. Scope

The system covered: the web app (PWA), the Rust CLI and SSH agent on macOS, the Cloudflare
API Worker with D1 and R2, the static hosting for the web app, the build and deploy pipeline,
and the user's Emergency Kit. It is a single-user product; there are no other users of the
same vault.

## 2. Assets

| ID | Asset | Why it matters |
|----|-------|----------------|
| AS-1 | Decrypted vault content (passwords, notes, TOTP secrets, SSH private keys) | The thing being protected |
| AS-2 | VMK and item DEKs | Decrypt AS-1 |
| AS-3 | Master password | With AS-4, unlocks everything |
| AS-4 | Account Secret Key (ASK) | With AS-3, unlocks everything; stored on devices |
| AS-5 | Recovery Key (RK) | **Alone** unlocks everything |
| AS-6 | Account auth key, recovery auth key, device keys, session tokens | Server access: download ciphertext, change envelopes, revoke devices |
| AS-7 | Metadata: email, item count/sizes, timing, devices, IP addresses | Privacy |
| AS-8 | Availability and integrity of the vault | Losing or silently corrupting data is a failure too |
| AS-9 | The app code delivered to the browser | Whoever controls it can capture AS-3 |

## 3. Trust boundaries

```mermaid
flowchart LR
  subgraph T1["Trusted while unlocked: user's devices"]
    pwa[PWA runtime]
    cli[CLI / agent process]
    ks[(Keychain / IndexedDB)]
  end
  subgraph T2["Untrusted for confidentiality and integrity"]
    api[API Worker]
    db[(D1 / R2)]
    net[Network]
  end
  subgraph T3["Trusted to deliver correct code (residual risk)"]
    host[Static hosting]
    ci[Build pipeline + deps]
  end
  kit[[Emergency Kit<br/>paper/offline]]
  pwa <--> net <--> api --> db
  host --> pwa
  ci --> host
  ci --> cli
  kit -.-> pwa
```

- **T1** — plaintext exists only here, only while unlocked.
- **T2** — may read, modify, delete, replay or withhold anything it stores or transmits.
  It must not be able to read AS-1..AS-5 or forge changes that clients accept.
- **T3** — the code we run. Compromise here defeats end-to-end encryption on the web; it is
  reduced, not eliminated (T-3).

## 4. Assumptions

1. The OS, browser and hardware of an **unlocked** device are not compromised.
2. The OS CSPRNG works.
3. Argon2id, HKDF-SHA-256, XChaCha20-Poly1305 and Ed25519, and their RustCrypto/WebCrypto
   implementations, are secure as used.
4. TLS to Cloudflare is not broken (but we do not rely on it for confidentiality of vault data).
5. The user keeps the Emergency Kit offline and private.
6. The user's master password has reasonable strength (warning shown otherwise).
7. Cloudflare as a platform may be compelled, breached or misconfigured; we design as if the
   server side is hostile (T2).

## 5. Adversaries

| ID | Adversary | Capability |
|----|-----------|------------|
| AD-1 | Network attacker | Observe/modify traffic (TLS assumed, but defence in depth) |
| AD-2 | Database thief | Full copy of D1 and R2 (breach, leaked backup) |
| AD-3 | Malicious or compromised server | Everything AD-2 can, plus change API responses live, replay, withhold, delete |
| AD-4 | Malicious code delivery | Ship modified web app JS (hosting/CI/Cloudflare account takeover) |
| AD-5 | Supply-chain attacker | Malicious npm/crates dependency or build tool |
| AD-6 | Thief of a locked device | Disk and browser-profile access, no password |
| AD-7 | Malware / attacker on an unlocked device | Reads memory, screen, clipboard, keystrokes |
| AD-8 | Revoked (formerly trusted) device | Holds old cache, ASK and possibly the VMK |
| AD-9 | Phisher | Lookalike site or fake prompts |
| AD-10 | Other local user/process on macOS | Tries the SSH agent socket or the cache files |
| AD-11 | Emergency Kit thief | Has ASK and RK |
| AD-12 | Online guesser | Calls auth endpoints at scale |

## 6. Threats and mitigations

Status: **M** = mitigated by design, **P** = partly mitigated, **A** = accepted residual risk.

| ID | Threat | Adversary | Mitigation | Status |
|----|--------|-----------|------------|--------|
| T-1 | Read vault from a stolen database | AD-2 | Only ciphertext stored; keys wrapped by KEKs derived from password **and** 128-bit ASK; server holds only public auth keys | M |
| T-2 | Offline password guessing from stolen database | AD-2 | Needs ASK (2^128) as well; Argon2id on top | M |
| T-3 | Modified web app captures password/ASK/plaintext | AD-4 | Separate app and API hosts and deploy credentials; strict CSP; no third-party scripts; reproducible builds with published hashes; service worker pins the bundle and warns on change; CLI as the more-trusted client | **A/P** — cannot be fully solved for a web app |
| T-4 | Server swaps ciphertext between items or presents old payload as new | AD-3 | AAD binds `account_id`, `item_id`, `revision` | M |
| T-5 | Server tampers with KDF params (downgrade) or envelopes | AD-3 | Params and salt in envelope AAD; client-side floor/ceiling on params | M |
| T-6 | Server forges a deletion | AD-3 | Tombstones are authenticated with the item DEK | M |
| T-7 | Server deletes data or refuses service | AD-3 | Local offline cache on every device; encrypted export | P (availability not guaranteed) |
| T-8 | Server injects a fake item | AD-3 | Server lacks the VMK, so it cannot produce a valid DEK wrap; fails to decrypt | M |
| T-9 | Server rolls back the vault or hides recent changes (fork) | AD-3 | Per-item revision in AAD; clients remember the highest revision and `vault_seq` seen and alert on decrease | P — a client that has never seen the newer state cannot detect withholding Accepting the server's data after a warning re-offers what the device had instead of dropping it (sync.md §7.1). A rollback that the sequence numbers do not reveal (other devices wrote until `vault_seq` caught up) is not detected; a manual resync repairs it. |
| T-10 | Stolen session token used to change keys or revoke devices | AD-1/AD-7 | Step-up signatures by `auth_sk` for sensitive operations; short-lived tokens; hashed at rest | M |
| T-11 | Locked stolen device: brute-force the cached envelope | AD-6 | Attacker has ASK from the device, so security = Argon2id cost × password strength; strength warning; user revokes device and rotates | P |
| T-12 | Emergency Kit stolen | AD-11 | RK alone recovers the vault. Recovery triggers a notice on all devices and revokes them, so the owner notices; rotation replaces RK. Optional recovery delay (Q-3) would stop online abuse but not an attacker who also has a database copy | **A/P** |
| T-13 | Malware on an unlocked device | AD-7 | Out of scope to prevent; reduce exposure: auto-lock, masked fields, clipboard clearing (native), SSH keys unloaded on lock | A |
| T-14 | Revoked device keeps reading the vault | AD-8 | Revocation blocks sync; **VMK rotation** makes later items unreadable to it. Data it already had stays exposed | P |
| T-15 | Malicious dependency | AD-5 | Minimal deps; lockfiles; `cargo deny`, `pnpm audit`; review new deps in an ADR; pinned toolchain | P |
| T-16 | Phishing site collects password | AD-9 | Installed PWA on a fixed origin; ASK is stored on enrolled devices so users rarely type it — a request to type it is a warning sign (UX copy says so); login signatures bind `api_origin` | P |
| T-17 | Online guessing / account enumeration | AD-12 | Login needs a signature from `auth_sk` (needs ASK); fake prelogin responses; login and recovery answer an unknown account like a real one and verify both signatures either way (stand-in key); rate limiting on auth and recovery endpoints | M **Accepted exception (M-1, owner, 2026-11-27):** `POST /v1/accounts` answers `409 email_taken`, so an attacker can learn that an email has an account (10 attempts per hour per IP). No vault data is exposed. Email verification would close it; it is not planned. **Narrowed 2026-11-29 (ADR 0027 §4, built):** servers have no sign-up; creation needs an admin-issued, single-use, per-email setup code checked before the email lookup, so without a code every attempt is `403 registration_closed`. Only a code holder can still see `409 email_taken`. **2026-12-26 (§4a):** the owner can also make open codes (any email, N accounts, no end date); a holder can probe emails until the code is used up, within the same rate limit, and a leaked open code lets a stranger create an account, never read a vault. |
| T-18 | Other local user uses the SSH agent | AD-10 | Socket in a 0700 directory, mode 0600, peer-uid check; keys only while unlocked | M |
| T-19 | SSH agent forwarding abused by a remote host | AD-3-like remote | Documentation: do not forward the agent to untrusted hosts; per-use confirmation in v1.1; the forwarded flag of a connection cannot be cleared by a later `session-bind` (fixed 2026-12-25), so a remote host never benefits from a pre-approval (ADR 0028) | A (v1) |
| T-20 | Secrets leak through logs, errors, URLs, crash reports | all | No secrets in logs (secret types have no `Debug`, enforced at compile time), uniform errors, no analytics, canary-secret test in CI | M |
| T-21 | Clipboard read by other apps or kept in history | AD-7 | Explicit copy only; native clears after 30 s; PWA cannot clear (UI says so) | P |
| T-22 | Old password still unlocks a device that has not synced since a password change | AD-6 | Documented; other devices update on next sync; to cut off a lost device, revoke + rotate | A |
| T-23 | Weak randomness | — | OS CSPRNG only; fail closed; test-only deterministic RNG blocked in release | M |
| T-24 | Bugs in our composition (wrong AAD, label reuse, nonce reuse) | — | Spec review gate, test vectors with an independent implementation, fuzzing, no `unsafe` in core | P (needs review) |
| T-25 | XSS in the web app reads unlocked secrets | AD-4-like | React escaping, no `dangerouslySetInnerHTML` with item data, strict CSP, Trusted Types where supported; item URLs rendered as text and opened with `noopener` | P |
| T-26 | Cross-site requests against the API | AD-9 | Bearer tokens (no cookies), CORS allows only the app origin | M |
| T-27 | Stolen encrypted export file | AD-2-like | The file holds only what D1 already stores (unlock envelope + records, ADR 0017); opening it needs the password **and** ASK of the time it was made | M |
| T-28 | Records silently removed from an export file | AD-2-like | Changed, swapped or replayed records fail authentication; whole-record removal is not detected (same as deleting the file) | A |
| T-29 | Someone with the device and an enrolled biometric (another enrolled finger, coercion) opens the vault without the password (V1.1, Apple only) | AD-6 | Opt-in, off by default; `.biometryCurrentSet` (new enrollments invalidate it); password needed every 14 days and after a restart; a biometric session cannot do step-up operations or export (crypto §8.4, ADR 0021) | A (owner accepted with ADR 0021, 2026-11-27). Scope note (ADR 0024, proposed): the 14-day and restart rules are app-enforced policy; they hold against an attacker limited to the app's UI, not against code that can run in the app's Keychain access group and read a leftover `BUK` plus wrap (a passcode entry is then enough). ADR 0024 proposes deleting `BUK` and the wrap on any policy failure to narrow this |
| T-30 | Quick fill (iOS, V1.1, off by default) leaves a plaintext list of sites and usernames in the system AutoFill identity store, readable by iOS and by anyone who can read the device's data while it is unlocked or unprotected | AD-6/AD-7 | Opt-in with a plain explanation in Settings › AutoFill. Registers only domain, username and item id (`CredentialIdentityPlanner` takes `CredentialIdentity` and emits those three fields; never a password, one-time code secret, title, note or tag; at most 2000 entries). Only the unlocked app writes (the extension writes nothing). Cleared with `removeAllCredentialIdentities()` when Quick fill is turned off, on sign-out, account removal, device revocation, recovery start, and whenever iOS reports UrKey disabled; a failed removal is retried on the next unlock or sync. Stays on the device; the server never sees it (ios-app.md §6.7, ADR 0022) | A (accepted with the opt-in design; the owner may leave it off) |
| T-31 | Guessing the master password through the app or the AutoFill extension UI (unlocked or borrowed device) | AD-6 | Escalating waits after 5 wrong passwords (30 s … 15 min cap), counted before Argon2id runs, shared by the app and the extension in `unlock-throttle.json`, monotonic clock within a boot, fail-closed on a damaged file but never permanent, no wipe (ADR 0025). Biometric unlock stays available and does not reset the counter | P (UI-level only: a file-level attacker can delete the counter; offline guessing is limited by Argon2id and the Secret Key, T-11. Web app and CLI not covered yet) |
| T-32 | A pre-approved application (V1.1 macOS agent) signs without a prompt for something hostile running inside it or driving it | AD-7 | Off by default, per application and key; the running application is checked by code signature, not by name; forwarded requests and anything that cannot be checked still ask; a Touch ID key asks for the finger unless the finger itself approved that application for it (owner request 2026-12-30); no keys while locked; removed on sign-out (ADR 0028). Residual: any script inside an approved terminal can sign | P (owner to accept, O-29) |
| T-33 | Harvest now, decrypt later: ciphertext or TLS traffic copied today is attacked with a future quantum computer | AD-2/AD-3 | No public-key encryption or key agreement protects vault data or vault keys, so Shor's algorithm has nothing to work on: items, DEKs and the VMK are sealed with 256-bit XChaCha20-Poly1305, and the KEKs come from HKDF over random secrets (§6a) | M for the vault. **Not covered:** Ed25519 sign-in (a future forger could act as the user, not decrypt; ADR 0029, proposed) and SSH keys |
| T-34 | A vault on this Mac only (ADR 0027 §7, macOS) is the only copy: a lost, erased or broken Mac loses it; its files also hold the recovery envelope, which otherwise only the server has | AD-6, accidents | Said before setup; reminders to export an encrypted copy; deleting must be typed; an unreadable vault is never replaced without that; key changes survive a crash between any two writes. The envelope is sealed under the 256-bit Recovery Key, so a thief of the files gains no guessable target | **Accepted:** without an export, loss of the Mac is loss of the vault. No server means no remote revocation and no rollback check: someone who can write the files can put back an older copy |
| T-35 | A local program raises the "Unlock UrKey for SSH?" dialog of the V1.1 macOS agent, to get the master password typed, an unlock or a signature | AD-7 | The dialog names the program, the checked application and the server key; it cannot be read by the program; one unlock allows one signature on that connection only; never for forwarded connections or behind the Mac's lock screen; 30 s quiet after a refusal; wrong passwords are throttled (ADR 0025, ADR 0030). Residual: a program can draw a look-alike dialog, as for any password prompt; Touch ID or unlocking in UrKey itself avoids it | P (accepted, ADR 0030) |

### 6a. Harvest now, decrypt later: what was checked (2026-12-25, self-review)
Checked in crypto §3–§7 and the code; it is not the independent review (O-9).
- **What an attacker can harvest:** the envelopes, DEK wraps and item ciphertext (server copy, export file or recorded TLS), KDF salt and parameters, public keys, signatures.
- **No quantum-breakable encryption.** The only elliptic-curve use in our crates is signing (`ed25519-dalek`; `ssh-key` with P-256/Ed25519 for the user's SSH keys).
  There is no ECDH, RSA or sealed box in the core, web, CLI or Apple code. Breaking TLS yields the same ciphertext the server has.
- **Broken Ed25519 keys do not lead to the vault key.** `auth_seed` and `KEK_unlock` are independent HKDF outputs; recovering the signing scalar from `auth_pk` does not
  reveal `U`, the password or the ASK.
- **Smallest margin: the 128-bit ASK**, and only for an attacker who also knows the master password. NIST's draft SP 800-131A Rev. 3 expects 128-bit symmetric keys to
  stay secure for the foreseeable future, because Grover's search must run in sequence. ADR 0029 proposes 256 bits. The recovery path is 256-bit already.
- **Harvested copies stay harvested.** Changing the password, ASK or VMK later does not protect a copy made before; if its password **and** ASK leak one day, it opens.
- **Rule to keep this true:** R-PQ-10 (draft). Enrollment approval by QR code (R-DEV-4) and any future sharing would need key agreement, so they need a hybrid
  post-quantum one from the start.

## 7. Metadata visible to the server (AS-7)

Visible by design: email, `account_id`, KDF salt and params, auth/recovery public keys,
device list (name, platform, first/last seen, revoked), item ids, revisions, padded sizes,
tombstone flags, timing of every request, IP addresses and user agents (Cloudflare logs),
snapshot sizes and times.

Not visible: item types, titles, usernames, URLs, notes, passwords, TOTP secrets, SSH keys,
item count per type, folder/tag structure, search terms.

Accepted for v1. Possible later reductions: device names encrypted under the VMK, coarser
size buckets.

### 7a. Item icons (ADR 0026, proposed)

Item icons are stored inside the encrypted item, so the server sees nothing about them beyond the
(padded) record size. While the user edits a login in a native app, the app fetches the icon of the website they typed,
once (a Settings switch turns this off). It asks **Google's icon service** for the host name (owner decision 2026-12-29),
and the site itself when Google has no icon. **Google therefore learns which websites the user has logins for**, with the
IP address and the time; the asked site learns the IP address and the time. Neither gets a path, a title, a user name,
cookies, credentials or a referrer, and private or local hosts are not named to Google. Fetched images are decoded
locally, re-encoded as small metadata-free PNGs, size-capped, and redirects are limited to https and
away from private addresses (basic SSRF guard).

## 8. Security invariants

These must always hold; each has (or will have) a test.

1. No request body sent to the API contains `PW`, `ASK`, `RK`, `VMK`, a DEK or item plaintext
   (request-capture test with canary values).
2. Every stored or transmitted encrypted object parses as a §6.1 container of the expected kind.
3. Changing the password or ASK leaves every item container byte-identical.
4. After VMK rotation, no container references the old `vmk_id`.
5. After lock, no unlocked-session handle works and the agent holds no keys.
6. A revoked device's tokens and refresh signatures are rejected.
7. Decrypt failures are indistinguishable to the caller.
8. Release builds contain no `test-vectors` feature.

## 9. Out of scope

- Fully compromised endpoints (AD-7) beyond the reductions in T-13.
- Physical side channels, cold-boot attacks on RAM.
- Coercion of the user.
- Cloudflare's own infrastructure security beyond treating it as untrusted (T2).
- Traffic analysis beyond §7.
- Features outside v1 scope (sharing, browser autofill, iOS).

## 9a. Implementation status (2026-11-26, before the independent review)

- **T-3 / T-25:** the app is served by its own assets-only Worker. Its `_headers` file sets
  `default-src 'none'`, `script-src 'self' 'wasm-unsafe-eval'`, `style-src 'self'`, a
  `connect-src` limited to the API origin, `frame-ancestors 'none'`, and
  `require-trusted-types-for 'script'` with a single `urkey` policy. Playwright runs the
  production build and fails on any CSP or Trusted Types violation. Radix's scroll lock injected
  `<style>` elements, so it was replaced by a CSSOM-only shim instead of weakening `style-src`.
- **T-3:** the release hash (SHA-256 over the served files) is reproducible, which CI checks.
  It is shown in Settings › About and published in `release.json`. The service worker pins the
  cached release; once a vault is in the browser, a new release waits for the user's approval in a banner.
  Without a vault the landing page takes it by itself (R-SEC-12): there is nothing to protect yet, and a
  first visit trusts the current release anyway. The hash is only
  compared when the user does it: nothing checks it against an independent source yet.
  The service worker checks every file of a release against the SHA-256 it was built with before
  storing any. This stops half-deployed or altered files from being pinned; it does not stop an attacker
  who can replace `sw.js` as well.
- **T-20:** the tests check that storage (IndexedDB, the export file) contains no plaintext,
  and that error messages are fixed strings. A full canary test over console output, DOM
  attributes and URLs is part of the review checklist.
- **T-21:** the CLI prints a field only on request (`--field`). `urk item copy` puts it on the
  clipboard and a detached helper clears it after 30 s if it is unchanged (R-ITEM-7). The helper
  gets the value on stdin, not as an argument, so `ps` never shows it.

## 10. Residual risks for the owner to accept

1. **T-3** — the web app is only as trustworthy as its delivery path. The same holds once for a Mac app or `urk` installed with
   the site's `/install.sh`: whoever controls the site controls that script.
2. **T-12** — anyone holding the Recovery Key can take over the vault.
3. **T-9** — the server can hide recent changes from a device that never saw them.
4. **T-14** — data already on a revoked device stays exposed.
5. **T-11 / T-22** — a stolen device's protection rests on the master password.
6. **T-28** — an export file can lose whole records without detection.
7. **T-17 / M-1** — account creation reveals whether an email is registered, now only to someone
   holding a valid setup code (ADR 0027 §4).

## 11. Review triggers

Revisit this document when: a new client type or platform is added, a new item type stores a
new kind of secret, the server gains any decrypt capability, sharing is introduced, or a
dependency in the crypto path changes.
