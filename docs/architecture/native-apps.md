# Native Apple apps — N2 design (macOS app on UrkeyKit)

Status: **Approved by the owner, 2026-11-27** (O-19), with the §8.2 defaults and the §8.3 R-MAC-2 evidence proposal. Written before any N2 code, as `PROGRESS.md`
asks. Binding inputs: ADR 0019–0023, crypto spec §7, §8.2, §8.4, `sync.md`, `data-model.md`,
`docs/ux/`. Requirements: R-NAT-1/2, R-MAC-1, R-MAC-2, R-MAC-4, R-MAC-5. Deferred from N2: Touch ID
(R-MAC-3, kind 0x08), the app-hosted SSH agent and its confirmation (R-SSH-5/7, ADR 0023), iOS and
the AutoFill extension (R-IOS-*, ADR 0022). The design leaves room for each (§9).

The rule from R-NAT-1 shapes everything: **the Swift layer stores bytes, does HTTP, signs with the
device key and draws UI. Every rule about keys, records and sync lives in `client-core`.** The web
worker (`apps/web/src/core/worker.ts`) is the reference platform layer; UrkeyKit is its Swift
port, with the CLI (`crates/cli/src/profile.rs`) as the reference for Keychain use.

---

## 1. Packages and module boundaries

```text
apps/apple/
  UrkeyCore/            (exists, N1) generated UniFFI bindings + UrkeyFFI.xcframework
  UrkeyKit/             (new) Swift package, two library targets:
    Sources/UrkeyKit/       services: no SwiftUI, no AppKit except small #if-guarded adapters.
                            Linked later by the iOS AutoFill extension (ADR 0022).
    Sources/UrkeyAppModel/  @MainActor @Observable view models and the app state machine.
                            Imports Observation, not SwiftUI, so it is unit-testable.
    Tests/UrkeyKitTests, Tests/UrkeyAppModelTests, Tests/UrkeyE2ETests (gated, §6.3)
  Urkey.xcodeproj       (new) app target "Urkey" (macOS now; iOS added in N3), UI tests
  Urkey/                (new) SwiftUI views, Theme, entitlements, Info.plist, Config/*.xcconfig
  UrkeyTests/           (new) app-hosted tests that need entitlements (Keychain access group)
  UrkeyUITests/         (new) XCUITest flows
```

Dependencies: `UrkeyCore` ← `UrkeyKit` ← `UrkeyAppModel` ← app. Apple frameworks only:
Foundation, Security, CryptoKit, Network, Observation, os, AppKit (adapters, app), SwiftUI (app).
No third-party Swift packages (R-REL-3); `Package.resolved` must stay empty.

### 1.1 UrkeyKit public surface

| Type | Kind | Responsibility |
|------|------|----------------|
| `SecretBytes` | `final class`, immutable | Owns a heap buffer, wiped with `memset_s` in `deinit`. Empty `customMirror`, no `CustomStringConvertible` (the Swift form of O-2). The only type that carries passwords, Secret Keys, seeds into Core. |
| `SecretStore` | protocol | `read/write/delete(SecretName)`. Impl: `KeychainSecretStore`, `InMemorySecretStore` (tests, UI-test mode). |
| `SecretName` | enum | `.accountSecretKey(accountId:)`, `.deviceSeed(deviceId:)`; reserved: `.biometricUnlockKey(accountId:)` (N-later, ADR 0021). |
| `DeviceIdentity` | struct | `deviceId` (b64url, 16 B) + `publicKey` (32 B). `create(in:)`, `delete(from:)`. |
| `DeviceSigner` | struct | `sign(_ message: Data) throws -> Data` with CryptoKit Ed25519, seed read per call (§2). |
| `VaultStore` | protocol | Profile and sync-state files (§3). Impl: `FileVaultStore`, `InMemoryVaultStore`. |
| `HTTPTransport` | protocol | `send(URLRequest) async throws -> (Data, HTTPURLResponse)`. Impl: `URLSessionTransport`, `FakeTransport` (tests). |
| `APIClient` | struct | Builds requests for the endpoints in `api.md`, maps errors to `APIError(status, code)`. |
| `SessionManager` | actor | Bearer token (memory only), refresh with the device key, one retry on `401 unauthorized`, `device_revoked` / unknown-device detection. |
| `CoreActor` | actor | Owns the single `UrkeyCore.Core`; typed wrappers; persists sync state after every mutation (§1.3). |
| `SyncEngine` | actor | The sync loop of `sync.md` §10 (§4.6). |
| `AccountService` | actor | Flows without an existing local account: create, sign in, recovery. Returns a `VaultSession`. |
| `VaultSession` | actor | One configured account: unlock/lock, sync, items, key changes, devices, export, sign-out. Publishes `AsyncStream<VaultEvent>`. |
| `AutoLock` | `@MainActor final class` | Idle timer + lock triggers (§4.12). |
| `ClipboardService` | `@MainActor final class` | Concealed copy, 30 s clear if unchanged (§4.13). |
| `Environment` | struct, `Sendable` | Injected dependencies: secret store, vault store, transport, `any Clock<Duration>`, wall clock `() -> Date`, API origin, client version, `fastKDF` (DEBUG only). |

Errors that reach the UI are one enum, `UrkeyError` (`locked`, `couldNotUnlock`, `secretKeyMissing`,
`network`, `rateLimited`, `updateRequired`, `revoked`, `server(status, code)`, `invalid(code)`,
`unconfirmed`). It carries only Core codes and HTTP codes, never values (CLAUDE.md, crypto §10).
`CoreError.code == "decrypt"` maps to `couldNotUnlock` everywhere (one message for wrong password,
wrong Secret Key, damaged envelope).

### 1.1a Portability (owner request, 2026-11-27)

The owner may build Linux and Windows clients later. UrkeyKit therefore keeps every platform
dependency behind a small protocol: `SecretStore` (Keychain here; Secret Service or DPAPI there),
`VaultStore`, `HTTPTransport`, the clock, and later the clipboard and idle/lock event sources. Rules
that stay in the Rust `client-core`, not in Swift: key hierarchy, records, sync, conflicts. A
Linux/Windows client would reuse `client-core` directly and re-implement these protocols; this
document's flows (§4) are the reference for it. Apple types (Keychain, CryptoKit, AppKit) must not
appear in a shared protocol's signature. Not built now.

**App Transport Security (task 9):** the app's `Info.plist` must allow `http://localhost` (and
the local network) for development against `cf dev`; production origins are `https` only.

### 1.2 Concurrency model (Swift 6 strict concurrency)

| Isolation | Who | Why |
|-----------|-----|-----|
| `CoreActor`, custom executor on `DispatchSerialQueue("dev.urkey.core")` | the `Core` handle | ADR 0020: one actor touches the Rust object. A dedicated queue keeps Argon2id (1–2 s) off the main thread **and** off the cooperative pool. |
| `@MainActor` | view models, `AppModel`, `AutoLock`, `ClipboardService`, AppKit adapters | UI state and `NSPasteboard` / `NSWorkspace`. |
| default actors | `SessionManager`, `SyncEngine`, `VaultSession`, `AccountService` | Network orchestration. |

```swift
public actor CoreActor {
    private let queue = DispatchSerialQueue(label: "dev.urkey.core", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    private let core: Core            // UrkeyCore; never leaves this actor
    private let store: any VaultStore
    private var persistSuspended = false   // true while a keyset change waits for re-unlock
    private(set) var lockEpoch: UInt64 = 0 // bumped by lock(); orchestrators compare after awaits
}
```

Rules:
1. **CoreActor methods never `await`.** Each call (Core call + JSON decode + file write) is
   atomic with respect to every other call, so actor re-entrancy cannot interleave half a step.
2. Orchestrators (`SyncEngine`, `VaultSession`) await HTTP between Core calls. After every
   await they compare `lockEpoch`; if it changed they stop without touching Core. A Core call on
   a locked core fails with `locked` anyway; a push answered after lock is re-sent later with the
   same `mutation_id` (idempotent, R-SYNC-5).
3. Only `Sendable` values cross isolation: decoded model structs, `Data`, `SecretBytes`
   (immutable after `init`, so `@unchecked Sendable` is sound).
4. Static Core functions with no state (`generate_password`, `totp_preview`, `parse_otpauth`,
   `import_ssh`, `parse_secret_key`) are free functions in UniFFI; call them from any isolation.

### 1.3 CoreActor API (typed wrapper over `client-core`)

Core speaks JSON strings; CoreActor decodes outputs into `Codable & Sendable` structs
(`ItemSummary`, `ItemDetail` with concealed fields `nil`, `EditableItem`, `SyncCounts`,
`PullReport`, `PushReport`, `ConflictPair`, `SecurityEvent`, `TotpCode`, `Generated`). Decoders are
tolerant of extra keys and tested against JSON produced by the real Core (§6.1).

```swift
extension CoreActor {
    // state
    func load(account: AccountStateJSON?, sync: String) throws
    func lock()                                   // exportSync → store, then core.lock(), epoch += 1
    func unlock(password: SecretBytes, secretKey: SecretBytes) throws
    func unlockWithRotation(password: SecretBytes, secretKey: SecretBytes,
                            old: AccountStateJSON, new: AccountStateJSON) throws
    // items (mutations persist before returning)
    func listItems() throws -> [ItemSummary];  func search(_ q: String) throws -> [String]
    func item(_ id: String) throws -> ItemDetail; func itemForEdit(_ id: String) throws -> EditableItem
    func reveal(_ id: String, _ field: ConcealedField) throws -> String
    func save(id: String?, item: EditableItem, now: Date) throws -> String
    func delete(_ id: String) throws;  func totp(_ id: String, at: Date) throws -> TotpCode
    // sync
    func cursor() throws -> UInt64
    func applyChanges(_ page: Data) throws -> PullReport      // persists unless persistSuspended
    func preparePush() throws -> Data?                        // nil when "" (nothing to send)
    func applyPush(request: Data, response: Data) throws -> PushReport
    func beginResync() throws; func finishRotation() throws; func acceptServerRollback() throws
    func suspendPersistence()                                 // keyset change (web: keysChanged)
}
```

`reveal` is the only path for concealed values. Copy goes `VaultSession.copy(id, field)` →
`CoreActor.reveal` → `ClipboardService.copy` without the value being stored in a view model
(the web's `copyField`, screens.md §7).

### 1.4 Secrets crossing the FFI (needs a small `apple-ffi` change, task 1)

ADR 0019 §3 says the password and Secret Key go into Rust "as `Vec<u8>` that the Rust side
wipes". Today `apple-ffi` takes `String` for `password`, `secret_key_text`, `recovery_key_text`,
`new_password`, `pem`, `passphrase`, and returns the new account's Secret Key inside a JSON
`String`. Swift `String`s cannot be wiped. Task 1 changes **only `apple-ffi`** (client-core and the
web are unchanged):

- Every secret input becomes `Vec<u8>` (Swift `Data`); `apple-ffi` turns it into
  `Zeroizing<String>` with `String::from_utf8` (`invalid: utf8` on failure) and calls client-core.
- `create_account` returns `CreatedAccount { request_json, message: Vec<u8>, account_id,
  secret_key: Vec<u8>, secret_key_text, recovery_key_text }`; `prepare_login` returns
  `PreparedLogin { request_json, message: Vec<u8>, secret_key: Vec<u8> }`; the `secret_key` field
  is removed from `request_json`. Both records are listed in `apple-ffi`'s `assert_not_debug!`.
- Swift passes `SecretBytes` as `Data(bytesNoCopy:count:deallocator: .none)`, so the only Swift
  copy is the `SecretBytes` buffer, wiped on release; UniFFI's RustBuffer becomes the Rust `Vec`
  that client-core wraps in `Zeroizing`.

Residual limits, stated honestly (same class as crypto §8.3 for the web): SwiftUI `SecureField`
binds to a `String` (the view model converts it to `SecretBytes` and sets the binding to `""` at
once); values Rust returns (`reveal_field`, the kit texts, `commit_change` bytes) are freed by
UniFFI without zeroing; `get_item_for_edit` puts an item's secrets in editor `String`s while
editing.

---

## 2. Device key

**Choice: CryptoKit `Curve25519.Signing`** (Ed25519). Reasons: Apple framework (no dependency);
`PrivateKey(rawRepresentation:)` takes the same 32-byte seed format the CLI stores
(`AuthKey::device_key_from_seed`), so the key format is shared; the seed never crosses the FFI;
CryptoKit keeps key bytes in zeroizing storage. `SecKey` and the Secure Enclave do not support
Ed25519 (ADR 0021). CryptoKit signatures are randomized (hedged) but are standard Ed25519
signatures; the Worker's strict WebCrypto verification accepts them. Consequence for tests:
compare **public keys** with RFC 8032 vectors, and verify signatures, never compare them.

### 2.1 What the device key signs (complete list)

The device key signs only messages that Core hands to the platform. Push, pull and step-up are
not device-signed (step-up is signed by `auth_sk` inside Rust).

| # | Flow | Core call that returns the message | Message (crypto §) | Sent as |
|---|------|------------------------------------|--------------------|---------|
| 1 | Create account | `create_account` → `message` | `LP("urkey/v1/sig/create") ‖ account_id ‖ SHA-256(payload)` (§7.1) | `sig_device` in `POST /v1/accounts` |
| 2 | Sign in | `prepare_login` → `message` | `LP("urkey/v1/sig/login") ‖ …` (§7.4) | `sig_device` in `POST /v1/auth/login` |
| 3 | Session refresh | `refresh_message(account_id, nonce, device_id)` | `LP("urkey/v1/sig/refresh") ‖ …` (§7.9) | `sig_device` in `POST /v1/auth/refresh` |
| 4 | Re-register (review N-2) | `prepare_relogin` → `message` | login message | `sig_device` in `POST /v1/auth/login` |
| 5 | Recovery login | `prepare_recovery_login` → `message` | `LP("urkey/v1/sig/recovery") ‖ …` (§7.7) | `sig_device` in `POST /v1/auth/recovery` |

Defence in depth: `DeviceSigner.sign` refuses any message whose prefix is not `LP` of one of the
four labels `urkey/v1/sig/{create,login,refresh,recovery}` (in particular `…/stepup`), with
`invalid: unexpected message`. A bug elsewhere then cannot turn the device key into a general
signing oracle.

```swift
public struct DeviceSigner: Sendable {
    let store: any SecretStore; let deviceId: String
    public func sign(_ message: Data) throws -> Data {
        try Self.checkLabel(message)
        guard let seed = try store.read(.deviceSeed(deviceId: deviceId)) else { throw UrkeyError.revoked }
        let key = try seed.withUnsafeData { try Curve25519.Signing.PrivateKey(rawRepresentation: $0) }
        return try key.signature(for: message)           // seed wiped when `seed` is released
    }
}
```

The seed is read from the Keychain for each signature and not cached: refresh happens at most every
few minutes, and nothing holds the key while the app is locked. Seed and `device_id` come from
`SecRandomCopyBytes` (OS CSPRNG, fail closed on a non-zero status).

### 2.2 Keychain items (R-MAC-2, crypto §8.4)

| Attribute | Value |
|-----------|-------|
| `kSecClass` | `kSecClassGenericPassword` |
| `kSecAttrService` | `dev.urkey.app` (the CLI uses `dev.urkey`; separate on purpose) |
| `kSecAttrAccount` | `ask:<account_id b64url>` or `device-seed:<device_id b64url>` (reserved: `buk:<account_id>`) |
| `kSecAttrAccessible` | `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` |
| `kSecAttrSynchronizable` | `false` (explicit) |
| `kSecUseDataProtectionKeychain` | `true` (macOS: the iOS-style keychain; required for access groups) |
| `kSecAttrAccessGroup` | `$(AppIdentifierPrefix)dev.urkey.shared` (shared later with the iOS extension) |
| `kSecAttrLabel` | `urkey Secret Key` / `urkey device key` (non-secret) |

- Writes are delete-then-add (no `SecItemUpdate`, so attributes are always the ones above).
- Errors map to `UrkeyError.invalid("keychain")` with the `OSStatus` number only; never values.
- **Scoping**: one account per installation in V1.1 (like the web app); names are still
  account/device-scoped so cleanup is exact and multi-account stays possible.
- **Lifecycle**: the device identity is created right before create/sign-in/recovery and stored
  before the server call; if the flow fails before the server accepts, it is deleted. Sign-out,
  revocation (after the export offer, §4.8) and recovery-from-lock delete `ask:` and
  `device-seed:` (and later `buk:`). A new sign-in always makes a new identity.
- **Without a team id** (ad-hoc "Sign to Run Locally", CI, `swift test`) macOS refuses the data
  protection keychain (`errSecMissingEntitlement`). DEBUG builds then fall back to the legacy login
  keychain with the same service/account (exactly the CLI's storage, crypto §8.2) and show a
  "Development keychain" badge in About. **Release builds never fall back.** See Q1.
  In the login keychain every ad-hoc build counts as another app: macOS asks before a new build reads an
  item of an earlier one, and `SecItemDelete` refuses it (`errSecInvalidOwnerEdit`, -25244). The store then
  deletes that one item, matched by service and account, with `SecKeychainItemDelete` (deprecated, but the
  only call that does it), so a vault of an earlier build can be removed or replaced (fixed 2026-12-26).

---

## 3. Persistence

**Files, not SQLite.** `SyncState` is already one JSON document (data-model §4.1 note); the CLI's
SQLite is only a key/value table around it. Two files plus UserDefaults avoid a database and are
easy for the iOS extension to read.

| What | Where | Format | Secret? |
|------|-------|--------|---------|
| Profile: `version`, `account_id`, `email`, `device_id`, `device_name`, `api_origin`, `account` (AccountState from `GET /v1/account`), `pending_account` (keyset change, §4.7), `kit_confirmed`, `needs_secret_key` | `<container>/urkey/profile.json` | Codable, `"version": 1`; unknown version → `invalid: profile version` | no: public data + ciphertext envelopes |
| Sync state (`Core::export_sync`) | `<container>/urkey/sync.json` | line 1: `{"format":"urkey-sync","version":1}`; line 2: Core's JSON verbatim | no: ciphertext + public metadata |
| Settings (auto-lock minutes, theme, density) | `UserDefaults` (app group suite when available) | plist | no |
| Secret Key, device seed | Keychain (§2.2) | raw bytes | **yes** |
| Session token | **memory only** (`SessionManager`) | — | yes |

- `<container>`: the App Group container (`containerURL(forSecurityApplicationGroupIdentifier:)`)
  when the app has the entitlement, else `~/Library/Application Support` inside the app's sandbox
  container. Directory mode 0700.
- Writes: `Data.write(to:options: [.atomic])` (temp file + rename) plus, on iOS,
  `.completeFileProtectionUnlessOpen`. A reader sees the old or the new file, never half of one.
  CoreActor writes `sync.json` inside the same synchronous call that changed Core.
- Nothing decrypted is ever written: no item titles in files, window restoration, Spotlight,
  `NSUserActivity`, logs or crash reports. Window title is `urkey` / `urkey — Locked`.
- **Session token in memory**: unlike the CLI (a new process per command), the app lives long; a
  refresh costs one challenge + one signature. The token is dropped on lock, so a locked app
  holds no credential except the Keychain items.
- **iOS extension later (ADR 0022)**: reads `profile.json` + `sync.json` from the App Group
  container and the Keychain items through the shared access group; never writes. Because the
  app writes by atomic rename, no file coordination is needed for a read-only reader (re-check in
  N4).

---

## 4. Flows

Notation: `C.` = CoreActor/Core call, `→` HTTP (`api.md`), `K.` Keychain, `F.` files, `S.` sign
with the device key (§2.1). All HTTP sends `urkey-client: macos-app/<version>`. `origin` is the
profile's `api_origin` with no trailing slash; it must equal the Worker's `API_ORIGIN`.

### 4.1 Create account (R-ACC-1/2)
1. Wizard collects email, password (+ confirm), device name (default "<Mac model name>"), server.
2. `DeviceIdentity.create`: `K.write(device-seed)`, new `device_id`.
3. `C.Core(deviceId)`; `C.create_account(email, pw, deviceJson, fastKDF)` → `CreatedAccount`.
4. `S.sign(message)` → `POST /v1/accounts {…request, sig_device}` → `SessionResponse` (token).
5. `→ GET /v1/account`; `C.set_account(account)`.
6. `K.write(ask:<account_id>, secret_key)`; `F.profile(kit_confirmed=false)`; `F.sync`.
7. Phase `emergencyKit`: show Secret Key, Recovery Key; Print / Save as text; user types the last
   4 characters of the Recovery Key → `kit_confirmed=true` → phase `unlocked`, start sync.
   Kit texts are dropped from memory when the step ends.
- Failure before step 4 succeeds: delete the device seed; nothing exists on the server.
  `409 email_taken`, `429`, offline: messages per screens.md §3.2.
- App quits during step 7: next unlock sees `kit_confirmed=false` and shows "Finish setup: save a
  new Recovery Key", leading to Replace Recovery Key (§4.9).

### 4.2 Sign in on a new device (crypto §7.4)
1. `→ POST /v1/auth/prelogin {email}` → `pre` (`account_id`, `kdf_salt`, `kdf_params`).
2. `DeviceIdentity.create`.
3. `→ POST /v1/auth/challenge {account_id, purpose:"login"}` → `{challenge_id, nonce}`.
4. `C.prepare_login(pre, pw, secretKeyText, challenge_id, nonce, deviceJson, origin)` → `PreparedLogin`.
5. `S.sign(message)` → `POST /v1/auth/login {…request, sig_device}` → token.
6. `→ GET /v1/account`; `C.set_account`; `C.unlock(pw, secret_key)`.
7. `K.write(ask:…)`; `F.profile(kit_confirmed=true)`; `F.sync("")`; phase `unlocked`; sync pulls
   from 0. (Argon2id runs twice, in steps 4 and 6, like the web; acceptable, optimise later.)
- `401 unauthorized` at step 5 → "Couldn't sign in. Check your email, Secret Key and master
  password." (one message). Failure after step 5: the server lists a device this Mac no longer
  has; delete the local identity and say so (the user can remove it in Devices).

### 4.3 Unlock (crypto §7.3, offline-capable)
1. Launch: `F.profile` + `F.sync` → `C.Core(deviceId)`, `C.set_account(account)`, `C.load_sync`.
2. `K.read(ask:…)` → missing → lock screen asks for the Secret Key (`needs_secret_key`).
3. If `pending_account` exists → §4.7 step 3. Else `C.unlock(pw, ask)`.
4. `decrypt` → "Couldn't unlock. Check your master password and try again." No attempt counter
   leaks which secret was wrong.
5. Success: phase `unlocked`, `AutoLock.arm()`, `SyncEngine.start()`.
- Secret Key typed on the lock screen (after rotation elsewhere, or a missing item):
  `parse_secret_key(text)` → `C.unlock(pw, bytes)` → on success `K.write(ask:…)`,
  `needs_secret_key=false`.

### 4.4 Session (crypto §7.9)
`SessionManager.ensureSession()` when no token or `expires_at - now < 60 s`:
1. `→ POST /v1/auth/challenge {account_id, purpose:"refresh"}`.
2. `refresh_message(account_id, nonce, device_id)` → `S.sign` → `POST /v1/auth/refresh
   {account_id, device_id, challenge_id, sig_device}` → token + `expires_at`.

Response handling for every authorized call:

| Response | Action |
|----------|--------|
| `401 unauthorized` with a token | drop token, `ensureSession`, retry once |
| `401 unauthorized` on refresh | server does not know this device (N-2): `unknownDevice` banner → §4.10 |
| `401 device_revoked` (any call) | §4.8 |
| `426 update_required` | stop sync, keep editing offline, "Update required to sync" |
| `429` | back off (60 s), status `error` |
| network failure | status `offline (n pending)` |

`POST /v1/auth/logout` on sign-out (best effort). Lock drops the token without calling the server.

### 4.5 Step-up helper (crypto §7.8) and lost responses
`stepup(path, operation, payload)`: `ensureSession` → `→ POST /v1/auth/challenge {account_id,
purpose:"stepup"}` (full session) → `C.stepup_request(operation, payload, challenge_id, nonce)` →
`POST path`. `keyChange` wraps it exactly like the web's `keyChange`: a 4xx is a refusal; a
network error or 5xx re-reads `GET /v1/account` after 0, 1, 3 s and compares a field of the
payload (`unlock_env`, `rauth_pk` or `vmk_id`); unreachable → `unconfirmed` (keep both secrets,
show the new kit anyway).

### 4.6 Sync loop (sync.md §10, D-14)
Triggers while unlocked: unlock, local edit (debounced 2 s), every 60 s, `NWPathMonitor` becomes
satisfied, app becomes active. One loop: `SyncEngine` has an `isSyncing` flag and a coalescing
`runAgain` flag. One cycle:
1. `ensureSession`.
2. **pullAll**: loop `→ GET /v1/sync/changes?since=<C.cursor()>&limit=500`;
   `410 resync_required` → `C.beginResync()` and continue; `C.applyChanges(page)` →
   `keyset_changed` → §4.7; stop when `done` or `rollback`. If any page had `events > 0`:
   `→ GET /v1/account` → `C.set_account` + `F.profile.account` (password / Secret Key changed
   elsewhere, sync.md §8.2); a `secret_key_rotated` event sets `needs_secret_key`.
3. **push**: up to 50 times: `C.preparePush()` → nil → stop; `→ POST /v1/sync/push` →
   `C.applyPush(req, resp)` (persists) → `keyset_changed` → §4.7.
4. pullAll again.
5. Publish `SyncCounts` (`C.status`): `pending`, `conflicts`, `quarantined`, `failed`,
   `rollback`, `unread_events` → UI sync state (§5.2).
`epoch` check after every await (§1.2). Errors end the cycle; the next trigger retries.

**`secret_key_rotated` rule (found by the e2e, task 6).** A device that signs in pulls the whole
feed, including old rotations, although it just typed the current Secret Key. A rotation event
sets `needs_secret_key` only if its `seq` is greater than this device's own `device_enrolled`
event (the server records one for every device, including the first). Without an enrolment event
of its own (after a server restore) only events new in that pull count.

### 4.7 Keyset change / vault-key rotation elsewhere (sync.md §8.4)
1. On `keyset_changed` (pull outcome or push report): `→ GET /v1/account` →
   `F.profile.pending_account = account`; `C.suspendPersistence()`; stop sync; `C.lock()`.
2. Phase `locked(.keysChanged)`: "Your vault key was changed on another device. Unlock to continue."
3. Unlock: `C.unlockWithRotation(pw, ask, old: profile.account, new: pending_account)` →
   `ensureSession` → pullAll → `C.finishRotation()` → `profile.account = pending_account`,
   `pending_account = nil` → resume persistence, save sync → normal unlocked state.

### 4.8 This device was revoked (sync.md §8.3)
1. `401 device_revoked`: stop sync, `C.lock()`, drop token, phase `revoked(pending: n)`.
2. Revoked screen: "This Mac was removed from your account." If `n > 0`: **Export unsynced
   changes** → password → `C.unlock` (offline, from cached envelope) → `C.export_vault(now_ms)` →
   save panel → `C.lock()`.
3. **Remove account from this Mac** (asks first; required before anything else): delete `ask:`, `device-seed:`,
   `profile.json`, `sync.json` → phase `welcome`.

### 4.9 Key changes (Settings › Security; each needs the master password in the dialog)
| Change | Core / HTTP | After acceptance |
|--------|-------------|------------------|
| Password (R-ACC-6) | `C.prepare_password_change(new)` → `keyChange("/v1/account/unlock-keys", "change_unlock_keys")` (applied: `unlock_env`) | `C.commit_change(account)` → `F.profile.account` |
| Secret Key (R-ACC-7) | `C.prepare_secret_key_rotation(pw)` → same endpoint | `C.commit_change` → new ASK bytes → `K.write(ask:…)`, wipe; show new kit |
| Recovery Key (R-REC-3) | `C.prepare_recovery_key()` → `keyChange("/v1/account/recovery-key", "replace_recovery_key")` (`rauth_pk`) | `C.commit_change`; show new Recovery Key with the last-4 confirmation; `kit_confirmed=true` |
| Vault key (R-DEV-3) | sync; `→ GET /v1/account` (`vault_seq`); `C.prepare_rekey(pw, vault_seq)`; stop sync; `keyChange("/v1/account/rekey", "rekey")` (`vmk_id`) | `C.commit_change` → pullAll → save; restart sync |
| Revoke device | `stepup("/v1/devices/revoke", "revoke_device", {device_id})` | offer "Also change your vault key" |
| Rename device | `→ POST /v1/devices/rename {device_id, name}` | refresh list |

Any failure: `C.discard_change()`. `unconfirmed`: show the new secret and say both work until
the app reconnects (web behaviour).

The master password requested by these dialogs is checked by Core itself (`prepare_*` derive from
it; a wrong one fails as `decrypt`).

### 4.10 Re-register an unknown device (review N-2, sync.md §7.1)
`→ prelogin {email}` → `→ challenge {purpose:"login"}` → `C.prepare_relogin(pre, challenge_id,
nonce, deviceJson, origin)` → `S.sign` → `POST /v1/auth/login` → token → `C.acceptServerRollback()`
→ sync. Rollback banner: **Accept the server's data** → `C.acceptServerRollback()` → sync.

### 4.11 Recovery (R-REC-1/2, crypto §7.7)
Starts from Welcome, or from the lock screen ("Forgot your password?"), which first confirms and
removes the local account (unsynced changes are lost; offer export needs the password, which
the user does not have). Then:
1. `→ prelogin {email}` → `account_id`; `DeviceIdentity.create`;
   `→ challenge {account_id, purpose:"recovery"}`.
2. `C.prepare_recovery_login(account_id, challenge_id, nonce, rk, deviceJson, origin)` → `S.sign`
   → `POST /v1/auth/recovery` → recovery token, `recovery_env`, `vmk_id`.
3. `C.open_recovery(account_id, vmk_id, recovery_env, rk)`; warning screen (signs out all other
   devices); new password.
4. `C.prepare_recovery_setup(newPw)` → `POST /v1/account/recover` (recovery bearer) → full token.
5. `→ GET /v1/account` → `C.commit_change(account)` → ASK bytes → `K.write(ask:…)` →
   `C.load_sync("")` → `F.profile` + `F.sync`.
6. Phase `emergencyKit` (new Secret Key + Recovery Key, last-4 confirmation), then offer "Also
   change your vault key?" (§4.9), then `unlocked`.

### 4.12 Lock and auto-lock (R-ACC-5, R-MAC-4)
`VaultSession.lock(reason)`: cancel sync → `C.lock()` (saves sync, wipes keys, `epoch += 1`) →
drop token → `ClipboardService.clearIfOwned()` → `AppModel` discards every unlocked view model
(no decrypted title stays referenced) → phase `locked(reason)`.

| Trigger | Source (macOS) | Reason shown on the lock screen |
|---------|----------------|---------------------------------|
| Manual | ⌘L (menu Vault › Lock), toolbar button, ⇧L outside text fields | — |
| Idle | `CGEventSource.secondsSinceLastEventType(.combinedSessionState, .null)` polled every 15 s; system-wide input idle ≥ setting (1, 5, **10**, 30, 60 min) | "Locked after 10 minutes of inactivity" |
| Sleep | `NSWorkspace.willSleepNotification` | "Locked when your Mac went to sleep" |
| Screen lock | distributed `com.apple.screenIsLocked`, plus `NSWorkspace.screensDidSleepNotification` | "Locked when the screen locked" |
| Fast user switching | `NSWorkspace.sessionDidResignActiveNotification` | "Locked when you switched users" |
| Quit | `applicationWillTerminate`: save sync, clear clipboard if owned | — |

Sleep, screen lock and user switch always lock (not optional in N2). Lock events count from the moment `start()` is
called, and a trigger that is already under way when `stop()` comes never locks. `AutoLock` takes protocols
`IdleSource` and `LockEventSource` (an `AsyncStream<LockEvent>`) plus `any Clock<Duration>`, so
all of the above is unit-tested with fakes.

### 4.13 Clipboard (R-MAC-5, R-ITEM-7)
```swift
@MainActor public final class ClipboardService {
    public init(pasteboard: any Pasteboard, clock: any Clock<Duration>, clearAfter: Duration = .seconds(30))
    public func copy(_ value: String) -> CopyReceipt   // receipt: clearsIn: 30 s
    public func clearIfOwned()                          // lock / quit
}
public protocol Pasteboard { var changeCount: Int { get }; func writeConcealed(_ s: String) -> Int; func clear() }
```
- `NSPasteboard` adapter: `clearContents()`, then `declareTypes([.string, concealed])`,
  `setString`, `setData(Data(), forType: concealed)` with
  `concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")`. Records the new
  `changeCount`.
- After 30 s (a `Task` sleeping on the injected clock): clear only if `changeCount` is still the
  recorded one. The value is not kept; nothing reads the pasteboard contents (also avoids macOS's
  paste-privacy prompt). A newer copy replaces the pending clear.
- Toast: "Password copied · Clears in 30 s" (design-principles §3.5), never the value.

---

## 5. macOS app (SwiftUI, macOS 26)

### 5.1 Scenes and navigation
```swift
@main struct UrkeyApp: App {
    @State private var app = AppModel.live()          // UrkeyAppModel
    var body: some Scene {
        Window("urkey", id: "main") { RootView().environment(app) }   // one window, one vault
            .commands { VaultCommands(app: app) }                      // ⌘L, ⌘N, ⌘F, ⌘E, copy shortcuts
        Settings { SettingsView().environment(app) }                   // ⌘, ; locked → "Unlock urkey…"
    }
}
```
`RootView` switches on `app.phase`. Unlocked: `NavigationSplitView` — sidebar (categories,
tags, Needs attention, sync indicator, Settings link), content (item list, `.searchable`, sort,
+ New menu), detail (item detail or editor). No `@SceneStorage` of item ids; selection is
cleared on lock. App Sandbox on, entitlements: `network.client`, `files.user-selected.read-write`
(export, SSH key import, kit as text), keychain access group and app group when a team id is set.

### 5.2 App state machine (`AppModel.phase`)
```swift
enum AppPhase { case launching, welcome, emergencyKit(KitModel), locked(LockReason?), unlocked, revoked(pending: Int) }
enum SyncUIState { case synced, syncing, offline(pending: Int), needsAttention(Int), error, updateRequired, unknownDevice }
```
| From | Event | To |
|------|-------|----|
| launching | no `profile.json` | welcome |
| launching | profile loaded | locked(nil) |
| welcome | create / recovery accepted by server | emergencyKit → (confirmed) unlocked |
| welcome | sign-in done | unlocked |
| locked | unlock ok | unlocked (sync starts) |
| locked | "Forgot password?" confirmed | welcome (local account removed) |
| unlocked | lock trigger (§4.12) | locked(reason) |
| unlocked | `keyset_changed` | locked(.keysChanged) |
| unlocked / locked | `device_revoked` | revoked(n) |
| revoked | "Remove account from this Mac", confirmed | welcome |
| unlocked | Settings › Remove account from this Mac, confirmed | welcome |

Syncing / offline / conflict are `SyncUIState` values inside `unlocked`, shown in the sidebar
footer and banners, not phases: the vault stays usable in all of them (R-SYNC-2).

### 5.3 Screens (docs/ux/screens.md → SwiftUI)
| screens.md | View | View model (UrkeyAppModel) |
|-----------|------|----------------------------|
| 3.1 Welcome | `WelcomeView` | `OnboardingModel` |
| 3.2 Create wizard + kit | `CreateAccountFlow`, `EmergencyKitView` (print via `NSPrintOperation`) | `OnboardingModel`, `KitModel` |
| 3.3 Sign in | `SignInView` (Secret Key field with live check-character validation via `parse_secret_key`) | `OnboardingModel` |
| 3.4 Lock | `LockView` (reasons, Secret Key field when needed, sync line) | `LockModel` |
| 3.5 Recovery | `RecoveryFlow` | `OnboardingModel` |
| 3.6–3.7 Sidebar, list | `SidebarView`, `ItemListView`, `ItemRow`, `TypeTile` | `VaultModel` (list, search, sort, filter) |
| 3.8 Detail | `ItemDetailView`, `FieldRow`, `ConcealedValue` (8 dots, re-mask after 30 s and on lock), `TotpView` (`TimelineView` 1 s) | `ItemDetailModel` |
| 3.9 Edit | `ItemEditorView`, custom fields, TOTP setup (otpauth paste) | `ItemEditorModel` |
| 3.10 SSH import | `SshImportView` (open panel / paste, passphrase) | `ItemEditorModel` |
| 3.11 Generator | `GeneratorView` (popover + sheet) | `GeneratorModel` |
| 3.12 Needs attention | `AttentionView`, `ConflictView` | `ConflictModel` |
| 3.13 Settings | `SettingsView` tabs: General (auto-lock, theme), Security (key changes, Secret Key display, export/restore, remove account), Devices, Activity, About | `SettingsModel`, `DevicesModel` |
| Revoked | `RevokedView` | `AppModel` |

`Theme` maps the design tokens (design-principles §3.2) to SwiftUI `Color`/`Font` values with
light/dark variants; type colours as in §3.3. Accessibility: every control labelled ("Copy
password", "Reveal password"), concealed values read as "Password, hidden", full keyboard use.

---

## 6. Testing

### 6.1 UrkeyKit unit tests (`swift test`, macOS; also `xcodebuild test` on an iOS simulator)
Real Rust Core with `fastKDF`; fakes for everything else: `InMemorySecretStore`,
`InMemoryVaultStore`, `FakeTransport` (scripted responses + request log), `ManualClock`,
`FakeIdleSource`, `FakeLockEvents`, `FakePasteboard`.

| Area | Tests |
|------|-------|
| `SecretBytes`, `B64URL` | wipe on release (observable through a test hook), no content in `String(describing:)`/`dump`, base64url round trips |
| Core models | decode JSON produced by the real Core for list/detail/status/pull/push/events; concealed fields are `nil` |
| `DeviceSigner` | RFC 8032 test 1 seed → expected public key; signature verifies; refuses `…/stepup` and unknown prefixes |
| `KeychainSecretStore` | write/read/replace/delete, **attributes include `WhenUnlockedThisDeviceOnly` and not synchronizable** (R-MAC-2 evidence). **Correction (task 3):** a bare package test bundle has no keychain entitlement on macOS *or* the iOS simulator (`-34018`), so these tests skip themselves there (probe) and must run in the app-hosted target of the Xcode project (§6.4, task 9). Without an entitlement a test checks that failures carry only the status number. |
| `FileVaultStore` | atomic write, unknown `version` rejected, sync header checked, round trip |
| `SessionManager` | refresh message signed and sent; 401 → one retry; refresh 401 → unknownDevice; `device_revoked` → revoked event; token dropped on lock |
| `SyncEngine` | pull pages until `done`; 410 → `begin_resync` then from 0; push loop; `keyset_changed` → pending_account + locked; epoch change mid-cycle stops; offline → counts |
| `keyChange` | 4xx refusal; 5xx + account shows change → applied; unreachable → `unconfirmed` and `discard_change` |
| `AutoLock` | idle threshold with `ManualClock`; each `LockEvent` locks with its reason |
| `ClipboardService` | concealed type written; clears at 30 s if unchanged; does not clear if another app copied; second copy resets; `clearIfOwned` |
| Log hygiene | `scripts/apple.sh lint` fails on `print(`, `debugPrint(`, `dump(`, `NSLog(` in `Sources/` and on `Logger` interpolation without `privacy: .public` of a code |

### 6.2 UrkeyAppModel tests
State machine transitions of §5.2 with a fake `VaultSession` protocol; lock discards item models;
copy goes through `ClipboardService` and no model property holds the value; password bindings are
emptied after submit.

### 6.3 End to end against the real Worker (test-only local API)
`Tests/UrkeyE2ETests` run only when `URKEY_E2E_API` is set (otherwise skipped with a message).
`scripts/apple.sh e2e` starts `pnpm --filter api e2e:server` (fresh local D1, `cf dev` on :8787),
waits for `GET /v1/health`, runs the suite with real `URLSessionTransport`, in-memory secrets and a
temp dir, then stops the server. Scenario: create (fast KDF) → add item → second `AccountService`
"device" signs in → pulls the item → edit on both → conflict → resolve → password change → device 2
pulls events, unlocks with the new password → revoke device 2 → its next call is `revoked`. This is
the proof that CryptoKit signatures, origins and payloads interoperate. Account creation is
rate-limited (10/hour/IP); `e2e:server` wipes state per run.

### 6.4 Xcode project tests
- `UrkeyTests` (app-hosted): Keychain against the data-protection keychain with the access group;
  runs only with a team id (owner, Q1), otherwise skipped.
- `UrkeyUITests` (XCUITest, macOS): app launched with DEBUG-only arguments `-UrkeyTestMode YES
  -UrkeyAPI http://localhost:8787 -UrkeyAutoLockSeconds 5` (in-memory secrets, temp store, fast
  KDF; compiled out of Release). Flows (R-MAC-1/4): create + kit confirmation; add login, search,
  reveal, copy (toast); edit, generator; TOTP; SSH import (test key from `tests/fixtures`);
  delete + undo; ⌘L lock → unlock; idle auto-lock after 5 s; Settings › Devices; change password;
  export. Sleep / screen lock / user switching: unit tests + manual checklist.
- `scripts/apple.sh test` = build core → UrkeyCore + UrkeyKit tests (macOS, iOS sim) → lint.
  `scripts/apple.sh uitest` = start local API → `xcodebuild test -project apps/apple/Urkey.xcodeproj
  -scheme Urkey -destination platform=macOS CODE_SIGN_IDENTITY=-` → stop API.
  `scripts/dev.sh apple` runs `test`; CI's macOS job (on demand) runs `test` and `uitest` (needs
  Node/pnpm on the runner).
- Manual (owner): Keychain attributes in Keychain Access on a team-signed build, real
  sleep/screen lock/user switch, clipboard manager skips concealed copies.

---

## 7. Work breakdown (ordered; one task per session/PR)

| # | Task | Files | Done when |
|---|------|-------|-----------|
| 1 ✅ | **Byte-typed secrets in `apple-ffi`** (§1.4): `Vec<u8>` inputs, `CreatedAccount` / `PreparedLogin` records, `assert_not_debug!` | `crates/apple-ffi/src/lib.rs`, `apps/apple/UrkeyCore/Tests/…`, `apps/apple/UrkeyCore/Sources/UrkeyCore/*.swift` | `cargo test -p apple-ffi`, clippy, `scripts/apple.sh test` green; no `String` parameter for a secret in `apple-ffi`; web tests untouched |
| 2 ✅ | **UrkeyKit skeleton + CoreActor**: `Package.swift` (Swift 6, macOS/iOS 26, depends on `../UrkeyCore`), `SecretBytes`, `B64URL`, `Environment`, `ManualClock`, Core models, `CoreActor` with the serial executor, `apple.sh` runs its tests + lint | `apps/apple/UrkeyKit/**`, `scripts/apple.sh` | tests of §6.1 rows 1–2 pass on macOS and the iOS simulator; lint rule active |
| 3 ✅ | **Storage + device key**: `SecretStore` (Keychain with §2.2 attributes, DEBUG legacy fallback, in-memory), `DeviceIdentity`, `DeviceSigner`, `FileVaultStore`, container locator | `UrkeyKit/Sources/UrkeyKit/{Storage,Device}/*` + tests | §6.1 rows 3–5 pass; attribute test passes on the iOS simulator |
| 4 ✅ | **Network + session**: `HTTPTransport`, `URLSessionTransport` (ephemeral, no cache/cookies, 60 s), `APIClient`, `SessionManager`, `FakeTransport` | `UrkeyKit/Sources/UrkeyKit/Network/*`, `Session/*` + tests | §6.1 `SessionManager` row passes |
| 5 ✅ | **Account flows + e2e harness**: `AccountService` (create, sign-in, recovery), `VaultSession` (unlock, lock, sign-out, revoked handling), `apple.sh e2e` | `UrkeyKit/Sources/UrkeyKit/Account/*`, `Tests/UrkeyE2ETests`, `scripts/apple.sh` | unit tests for each flow; `scripts/apple.sh e2e` passes create → sign-in on a 2nd device → revoke. **Done as:** create → sign-in on a 2nd device → wrong password / unknown email → recovery on a 3rd → the first two are `revoked` → sign-out. Revoking one device from another needs the step-up helper (§4.5), which is task 6; its e2e step is added there. |
| 6 ✅ | **Sync + key changes**: `SyncEngine` (§4.6–4.7, 4.10), `keyChange`/step-up, password / Secret Key / Recovery Key / vault key, devices list/rename/revoke, export/restore | `UrkeyKit/Sources/UrkeyKit/{Sync,Account}/*` + tests | §6.1 `SyncEngine`, `keyChange` rows pass; full e2e scenario (§6.3) passes. **Done:** the e2e covers item sync between two devices, an offline conflict resolved with "keep both", password and Secret Key changes seen by the other device, Recovery Key replacement, device list and revocation by step-up, and a vault-key rotation while a third device holds an unsynced edit. |
| 7 ✅ | **AutoLock + Clipboard** with AppKit adapters (`#if os(macOS)`) | `UrkeyKit/Sources/UrkeyKit/{Lock,Clipboard}/*` + tests | §6.1 rows pass; adapters compile for macOS, no-op stubs for iOS. **Notes:** the pasteboard protocol is `SystemPasteboard` (a bare `Pasteboard` collides with a system type on macOS); `AutoLock` locks once per `start()`; the quit trigger (`applicationWillTerminate`) belongs to the app (task 9). |
| 8 ✅ | **UrkeyAppModel**: `AppModel` phase machine, onboarding/lock/vault/detail/editor/generator/settings/devices/conflict models | `UrkeyKit/Sources/UrkeyAppModel/*` + tests | §6.2 passes; every transition of §5.2 has a test. **Done as:** the models depend on small protocols in UrkeyKit (`VaultSessionProviding`, `VaultData`, `AccountProviding`, `VaultTools`) that the real actors conform to, so the 51 tests use plain fakes (no crypto) and another platform can reuse the models. `LockReason` gained `.keysChanged`. Secrets typed into forms are emptied from the fields at once, even when the attempt fails. |
| 9 ✅ | **Xcode project + shell**: `Urkey.xcodeproj` (folder-synchronized groups, objectVersion 77, so later tasks only add files), `Base.xcconfig` + optional git-ignored `Local.xcconfig` for the team id, entitlements, sandbox; Welcome, create wizard + kit, sign in, lock, recovery, revoked; ⌘L; `Theme`; UI test: create → lock → unlock | `apps/apple/Urkey.xcodeproj`, `apps/apple/Urkey/**`, `apps/apple/UrkeyUITests/*`, `.gitignore`, `scripts/apple.sh uitest` | `xcodebuild build` and the first UI test pass ad-hoc signed. **Done as:** the app builds (Debug and Release, ad-hoc signed, sandboxed) and the screens render (see below). **UI test:** `scripts/apple.sh uitest` passes (create → Emergency Kit → ⌘L lock → wrong password refused → unlock, against the real local Worker, 17 s). It needed macOS Developer Mode (`sudo DevToolsSecurity -enable`, an owner step done on 2026-11-27). Also: the project file was written by hand (no generator is committed); `UrkeyKit.Environment` was renamed `UrkeyEnvironment` because it clashed with SwiftUI's `Environment` in every view; `UrkeyTests/ScreenshotTests` renders every screen to PNG offscreen (light and dark) with no permissions (`TEST_RUNNER_URKEY_SCREENSHOT_DIR=1`, images land in the app container's `tmp/urkey-screens`); the app-hosted Keychain attribute tests skip without a team id, so R-MAC-2 evidence still needs `Local.xcconfig` (O-18). |
| 10 ✅ | **Vault screens + settings + wrap-up**: split view, list/search/sort, detail (reveal, copy, TOTP), editor, generator, SSH import, needs attention, Settings tabs, export; all UI tests of §6.4; CI macOS job; docs (`overview.md`, `data-model.md` §4.3 "Apple apps", `CLAUDE.md` commands, manual checklist), `PROGRESS.md` | `apps/apple/Urkey/**`, `UrkeyUITests`, `.github/workflows/ci.yml`, docs | UI tests green locally; `scripts/dev.sh check` green; R-MAC-1/2/4/5 rows updated with evidence. **Done as:** split view (sidebar with categories, tags and needs-attention; list with search and sort; detail with reveal, copy, one-time codes and the SSH key section; editor; generator popover; SSH import; conflict view; toasts) and Settings (General, Security with the four key changes plus export and restore, Devices, Activity, About). Three UI tests pass (create → kit → ⌘L → wrong password → unlock; add login with the generator → reveal → copy → search → edit → delete; idle auto-lock). **Not done:** UI tests for TOTP, SSH import, Settings › Devices, change password and export (the models behind them are unit-tested); delete has a confirmation but no undo; the Needs-attention UI is tested only through its model and a rendered picture; `scripts/dev.sh check` was not re-run (nothing outside `apps/apple` and `scripts/apple.sh` changed). Lessons from writing the UI tests: query by identifier regardless of element type (selectable text is not a static text), scope menu items to their menu (`app.menuItems` also matches the Edit menu), query sheet buttons inside `app.sheets` (`app.buttons` also matches the Touch Bar), and never rely on `XCUIElement.screenshot()` (it captures whatever is in front of the window). |

Each task: run `scripts/dev.sh check` (Rust/web unchanged) and `scripts/apple.sh test`; report
results; no secrets in test output (test data only, fast KDF, `test-only` labels).

---

## 8. Risks, open questions, objections

### 8.1 Risks
| Risk | Mitigation |
|------|-----------|
| macOS data-protection keychain needs a provisioning profile (team id); ad-hoc builds cannot use the access group | DEBUG legacy fallback (CLI-equivalent), Release never; iOS-simulator attribute test in CI; owner-run app-hosted test (Q1) |
| Swift `String` secrets (SecureField, revealed values, editor) and UniFFI return buffers are not wiped | §1.4: bytes in, shortest lifetimes, view models dropped on lock; documented like the web's limits |
| `com.apple.screenIsLocked` is an undocumented notification | Also lock on `screensDidSleep`; idle lock still bounds exposure; manual check each macOS release |
| Universal Clipboard may forward a concealed copy to the user's other Apple devices; macOS has no public opt-out | Concealed + 30 s clear on this Mac; document in the copy toast help; iOS uses `.localOnly` (N3) |
| Hand-written `project.pbxproj` breaks easily | Folder-synchronized groups keep it tiny and stable; `xcodebuild -list` in `apple.sh` as a smoke check |
| XCUITest + `cf dev` on GitHub macOS runners (accessibility permission, Node) | CI is on demand; local `scripts/apple.sh uitest` is the gate, like `dev.sh check` |
| Two Argon2id runs at sign-in (~2–4 s) | Progress text; later a Core call that returns the derived unlock in one pass |

### 8.2 Open questions for the owner (each with the default I will use)
1. **Team id for development (O-18).** A free Personal Team would let the debug app use the real
   access-group Keychain and App Group now. *Default: no team id in N2; DEBUG legacy-keychain
   fallback; Release requires the team id.*
2. **Idle definition.** System-wide input idle (CGEventSource) or only idle inside urkey?
   *Default: system-wide* — a Mac left unattended locks even if urkey was in the background.
3. **App Sandbox for the macOS app.** *Default: on* (network client + user-selected files); ADR
   0023's agent socket in the group container stays compatible.
4. **Server choice in the UI.** *Default: a "Server" field under "Advanced" on create/sign-in,
   prefilled from the build setting* (self-hosting, ADR 0018), stored in the profile.
   **Changed 2026-12-26 at the owner's request:** the server comes from the build setting `URKEY_API_ORIGIN` (the public
   download gets the owner's server, release.md) and the forms don't name it. "Use my own server", last in the create, sign-in
   and recovery forms, opens a "Server address" field. `ServerAddress` turns the text into one exact origin (logins are signed
   for it): `https` when no scheme is typed, `http` for this machine only, no path. Leaving the field, or submitting, asks
   `GET /v1/health` whether it is an UrKey server; no email or setup code goes to an address that is not. About names the
   server only when it is the user's own.
5. **Restore from export in N2.** R-MAC-1 lists only export. *Default: include restore too*
   (parity with the web, one Core call).

### 8.3 Objections and deviations
- **No objection to ADRs 0019–0023.** Clarifications this design makes within them:
  ADR 0020's "file inside the App Group container" falls back to the sandboxed Application Support
  folder when no team id exists (macOS has no extension in V1.1); ADR 0020's "view models" live in
  a second target (`UrkeyAppModel`) of the same `UrkeyKit` package.
- **Code deviation from ADR 0019 §3**: `apple-ffi` takes secrets as `String`, not `Vec<u8>`.
  Task 1 fixes the code to match the ADR (no ADR change).
- **R-MAC-2 acceptance** ("test inspects attributes") cannot run on an ad-hoc-signed macOS CI
  build, **and (found in task 3) not in a package test bundle on the iOS simulator either.**
  Evidence moves to the app-hosted test target (task 9) on the simulator in CI, plus the owner's
  app-hosted macOS run with a team id. Until task 9 the attribute tests exist but are skipped. Needs the owner's agreement; to be
  recorded in `v1.1.md`'s change notes when accepted.
