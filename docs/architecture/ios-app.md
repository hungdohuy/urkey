# N4 design: native iOS app and AutoFill extension (R-IOS-1…4, R-IOS-6, ADR 0020, ADR 0022)

Status: **proceeding on the proposed defaults of §9 under the owner's standing /goal "continue follow the plan" (2026-11-28); the owner has not reviewed it yet and may change any default** (written 2026-11-28, before any N4 code). The decisions
are accepted (ADR 0020, ADR 0022); this document says how, and lists the choices that go beyond
the ADRs (§9). Inputs: `docs/requirements/v1.1.md`, ADR 0019–0022, `native-apps.md` (the N2
design, whose rules all carry over), `docs/ux/`. Biometric unlock (R-IOS-5, ADR 0021) is N5 and
out of scope here; the design leaves the hooks for it (§6.3).

## 1. Goal and scope

An iPhone and iPad app with the macOS app's features minus the SSH agent and export (R-IOS-1),
plus a Password AutoFill credential provider extension that fills logins and one-time codes in
Safari and apps (R-IOS-2), unlocks on its own and keeps nothing unlocked when it closes (R-IOS-3),
and writes only non-secret identities to the system store (R-IOS-4). Auto-lock on background and
device lock (R-IOS-6).

Out of scope: Face ID unlock (N5), the iOS SSH agent (v1.1 B1), passkeys, background refresh,
release signing and TestFlight (N6, owner). R-NAT-1 still shapes everything: Swift stores bytes,
does HTTP and draws UI; matching rules live in Rust.

## 2. Architecture

```text
 iOS app process ("Urkey", multiplatform target)       AutoFill process ("UrkeyAutoFill")
 ┌──────────────────────────────────────────┐          ┌──────────────────────────────────┐
 │ SwiftUI views (shared with macOS)        │          │ CredentialProviderViewController │
 │ UrkeyAppModel: AppModel, view models     │          │ AutoFillView (SwiftUI)           │
 │ UrkeyKit: VaultSession, SyncEngine, …    │          │ UrkeyAppModel: AutoFillModel     │
 │ CoreActor ── Core (Rust, read/write)     │          │ UrkeyKit: AutoFillSession        │
 └───────┬──────────────────────┬───────────┘          │ CoreActor ── Core (read-only)    │
         │ writes (atomic)      │ writes identities    └───────┬───────────────┬──────────┘
         ▼                      ▼ (opt-in, §6.7)               │ reads         │ reads
 App Group container     ASCredentialIdentityStore             │               │
 group.dev.urkey.shared  (domain, username, item id)           │               │
   urkey/profile.json  ◀───────────────────────────────────────┘               │
   urkey/sync.json                                                             │
 Keychain access group $(AppIdentifierPrefix)dev.urkey.shared  ◀───────────────┘
   ask:<account_id> (Secret Key), device-seed:<device_id>, later buk:<account_id> (N5)
```

The extension never talks to the server, never writes a file or Keychain item, and builds a fresh
`Core` for every request. The app is the only writer of the cache (ADR 0022 "Sync").

## 3. What is reused, what gets an iOS adapter

| Piece | iOS status | Notes |
|-------|-----------|-------|
| `UrkeyCore` (UniFFI + `UrkeyFFI.xcframework`) | as is | already built for `aarch64-apple-ios` and `-ios-sim`; tests already run on the simulator (`scripts/apple.sh test`) |
| `CoreActor`, `VaultSession`, `AccountService`, `SyncEngine`, `SessionManager`, `APIClient`, `URLSessionTransport`, `DeviceIdentity`, `DeviceSigner`, `FileVaultStore`, `Profile`, `SecretBytes` | as is | `FileVaultStore` already adds `.completeFileProtectionUnlessOpen` on iOS |
| `KeychainSecretStore` | as is, configured | `accessGroup` from Info.plist; `fallbackToLegacyKeychain: false` always (iOS has no legacy keychain) |
| `VaultContainer.defaultDirectory(appGroup:)` | as is | iOS returns the group container only with the entitlement; the app refuses to start the extension path without it (§4.3) |
| `UrkeyEnvironment` | configured | `platform: "ios-app"` (the server accepts `[a-z0-9-]{1,32}`), `APIClient.platform` stays the macOS default |
| `AppModel`, `OnboardingModel`, `KitModel`, `LockModel`, `VaultModel`, `ItemDetailModel`, `ItemEditorModel`, `GeneratorModel`, `ConflictModel`, `SettingsModel`, `DevicesModel` | as is | `sshAgentSetup` stays `nil` on iOS, so the agent never starts; `SSHAgentSettingsModel` unused |
| `ClipboardService` | as is | new `UIPasteboardAdapter: SystemPasteboard` (UrkeyKit, `#if os(iOS)`), below |
| `AutoLock` (`IdleSource`, `LockEventSource`) | as is | new iOS sources, below; `NoIdleSource`/`NoLockEvents` stay for tests |
| `LockReason` | +1 case | `.background(minutes:)`; device lock reuses `.screenLocked` with iOS text |
| `Profile` | +1 field | `revoked: Bool` (decoded as `false` when absent, version stays 1) so the extension can refuse a revoked device without network (§6.6) |
| SSH agent (`SSHAgentHost`, `SSHConfirmPolicy`, …) | not linked into UI | compiles for iOS (it does today); no socket, no Settings › SSH tab |
| Export, restore | hidden | R-IOS-1 (Q-N4-3) |

New UrkeyKit pieces (platform-neutral unless marked; no `UIApplication.shared`, so UrkeyKit stays
extension-safe):

- `UIPasteboardAdapter` (`#if os(iOS)`): `writeConcealed` uses
  `UIPasteboard.general.setItems([[UTType.plainText.identifier: value]], options: [.localOnly: true,
  .expirationDate: now + 90 s])`. `.localOnly` keeps it off Universal Clipboard; the expiry clears
  it even when the app is suspended and `ClipboardService`'s timer cannot run. `changeCount` does
  not read contents (no paste prompt). iOS has no concealed type; stated in the toast help.
- `BackgroundIdleSource: IdleSource`: `markBackground()` / `markForeground()` on the main actor,
  `secondsSinceLastInput()` = time since `markBackground()` on an injected `ContinuousClock` (counts
  device sleep), `0` while active. `AutoLock` keeps polling it unchanged; a new
  `AutoLock.checkNow()` runs one poll at once when the app returns to the foreground, so the vault
  never shows for a poll interval. Timeout "Immediately" locks in `markBackground()`.
- `ForwardedLockEvents: LockEventSource`: an `AsyncStream` the app feeds; the app forwards
  `UIApplication.protectedDataWillBecomeUnavailableNotification` (device lock) as `.screenLocked`.
- `AutoFillSession` (actor) and `ReadOnlyVaultStore` (§6), `CredentialIdentityPlanner` (§6.7),
  protocol `MemoryProbe` (`availableBytes() -> UInt64`; live: `os_proc_available_memory()`).

New in UrkeyAppModel: `AutoFillModel` (@MainActor @Observable, §6.1). Settings gets
`autoFillQuickFill: Bool` in `SettingsStore` and the iOS auto-lock choices (Q-N4-2).

New in Rust (ADR 0022 "Matching"): `vault-core/src/domain.rs` with a pinned, dated
`vault-core/data/public_suffix_list.dat` (`include_str!`, header records the download date and
commit), `registrable_domain(host) -> Option<String>` and `match_rank(item_host, requested_host)
-> Option<Rank>` (`Exact` > `SameSite`); `client-core` `Core::autofill_candidates(services_json)`
and `Core::credential_identities()`; both exposed in `apple-ffi` and wrapped as
`CoreActor.autofillCandidates(_:)` / `CoreActor.credentialIdentities()`. Hosts are compared
lower-cased ASCII; ports and paths ignored; an IP literal matches only exactly (Q-N4-6).

## 4. Xcode project and build

### 4.1 Targets (ADR 0020: one multiplatform app target plus the extension)

| Target | Change | Platforms | Bundle id |
|--------|--------|-----------|-----------|
| `Urkey` | becomes multiplatform: `SUPPORTED_PLATFORMS = macosx iphoneos iphonesimulator`, `SDKROOT = auto`, `TARGETED_DEVICE_FAMILY = 1,2`, `SUPPORTS_MACCATALYST = NO` | macOS + iOS | `dev.urkey.app` |
| `UrkeyAutoFill` (new) | `com.apple.product-type.app-extension`, folder `apps/apple/UrkeyAutoFill/` (synchronized group), links `UrkeyKit`, `UrkeyAppModel` | iOS | `dev.urkey.app.autofill` |
| `UrkeyTests` | multiplatform, hosted in `Urkey` | macOS + iOS | as is |
| `UrkeyUITests` | multiplatform; iOS tests in `UrkeyUITests/iOS/` (`#if os(iOS)`) | macOS + iOS | as is |

`Urkey` embeds `UrkeyAutoFill.appex` through an "Embed Foundation Extensions" copy phase whose
build file and target dependency carry `platformFilter = ios`. The project stays hand-written
(objectVersion 77, folder-synchronized groups), so later tasks only add files.

Shared SwiftUI code: `Theme.swift`, `ItemPresentation.swift` and `Messages.swift` move to a new
synchronized folder `apps/apple/Shared/` that belongs to both `Urkey` and `UrkeyAutoFill`. `Theme`
drops `NSColor` for a `#if`-guarded dynamic colour helper (`UIColor(dynamicProvider:)` /
`NSColor(name:dynamicProvider:)`); `Messages` takes the device word ("Mac", "iPhone", "iPad") from
one platform constant instead of hard-coding "this Mac". macOS-only files (`SSHPrompt.swift`, the
SSH tab, `NSPrintOperation` and `NSOpenPanel` uses) are wrapped in `#if os(macOS)`; iOS-only
files live in `apps/apple/Urkey/iOS/` wrapped in `#if os(iOS)`.

### 4.2 Build settings, Info.plist, entitlements

`Base.xcconfig` gains `IPHONEOS_DEPLOYMENT_TARGET = 26.0` and SDK-conditional settings:

```text
CODE_SIGN_ENTITLEMENTS[sdk=iphone*] = $(SRCROOT)/Config/Urkey-iOS.entitlements
INFOPLIST_FILE[sdk=iphone*]         = Config/Urkey-iOS-Info.plist
URKEY_APP_GROUP[sdk=iphonesimulator*] = group.dev.urkey.shared        // see 4.3
URKEY_KEYCHAIN_GROUP[sdk=iphonesimulator*] = $(AppIdentifierPrefix)dev.urkey.shared
```

`Local.xcconfig.example` gains the iOS device lines (`URKEY_APP_GROUP[sdk=iphoneos*] =
group.dev.urkey.shared`; iOS app group ids must start with `group.`, unlike the macOS
`$(TeamIdentifierPrefix)` form). New files in `apps/apple/Config/`:

| File | Content |
|------|---------|
| `Urkey-iOS.entitlements` | `keychain-access-groups` = `$(AppIdentifierPrefix)dev.urkey.shared`; `com.apple.security.application-groups` = `group.dev.urkey.shared` (no sandbox keys; iOS is always sandboxed) |
| `UrkeyAutoFill.entitlements` | the same two groups + `com.apple.developer.authentication-services.autofill-credential-provider` = true |
| `Urkey-iOS-Info.plist` | ATS `NSAllowsLocalNetworking`, `URKEY_*` keys as on macOS, `UIApplicationSceneManifest` (one scene), all orientations on iPad |
| `UrkeyAutoFill-Info.plist` | `NSExtensionPointIdentifier` = `com.apple.authentication-services-credential-provider-ui`, `NSExtensionPrincipalClass` = `$(PRODUCT_MODULE_NAME).CredentialProviderViewController`, `ASCredentialProviderExtensionCapabilities` = { `ProvidesPasswords`: YES, `ProvidesOneTimeCodes`: YES, `ShowsConfigurationUI`: NO }, `URKEY_*` keys |

The app icon set gains the single 1024 px iOS entry (`icon_512x512@2x.png` is 1024 px, brand.md §2).

### 4.3 Signing without a team id

- **Simulator**: ad-hoc ("Sign to Run Locally", `CODE_SIGN_IDENTITY = -`). Simulator builds embed the
  entitlements in the binary, and the simulator honours App Group and Keychain access-group
  entitlements without a provisioning profile, so the app and the extension share the container
  and the Keychain there with no team id. **N4.1 verifies this first** (an app-hosted test reads
  back a Keychain item and a group-container file written by the app). If the simulator refuses,
  the fallback is the existing test mode for UI tests and the extension is tested only through its
  model and `AutoFillSession` (§7), and the owner's team id becomes the only way to run it.
- **Device** (`iphoneos`): needs `Local.xcconfig` with the team id (O-18). Without it the iOS
  device build is not attempted by any script. AutoFill on a real device, the Safari and app
  manual tests, and the memory measurement (§6.3) all wait for O-18.
- Release builds never use test mode, fast KDF or in-memory stores (unchanged rule, native-apps §6.4).

### 4.4 `scripts/apple.sh`

- `ios`: `xcodebuild build -scheme Urkey -destination "id=$(simulator_id)"` into
  `target/apple/DerivedData-Urkey-iOS` (builds the app and the embedded extension).
- `uitest --ios`: like `uitest`, against the local Worker, `-destination "id=$sim"`.
- `lint` also scans `apps/apple/{Urkey,Shared,UrkeyAutoFill}` (today it only scans package
  `Sources`, so app code is not covered).
- The `Urkey` scheme's test action sets `systemAttachmentLifetime = keepNever` so XCTest does not
  attach automatic screenshots on failure (owner rule: no UI capture).

## 5. iOS app (SwiftUI)

### 5.1 Scene and navigation

`UrkeyApp` on iOS: `WindowGroup { RootView(app:) }` (one scene; `UIApplicationSupportsMultipleScenes
= NO`), no `Settings` scene. `RootView` switches on `app.phase` exactly as on macOS. Unlocked:
one `NavigationSplitView` (sidebar · list · detail) with `preferredCompactColumn: .content`, so
iPad shows the columns (screens.md §2.2) and iPhone collapses to a stack that opens on the list
with search pinned (screens.md §2.3). **+ New** is a toolbar button on iPad and a bottom-trailing
floating button on iPhone; Settings is a sidebar row and a toolbar button, pushed as a `Form`.
Hardware-keyboard shortcuts on iPad: ⌘L lock, ⌘N new, ⌘F search (`.keyboardShortcut`).

### 5.2 Screens (from the macOS views; brand tokens from `Shared/Theme.swift`)

| screens.md | iOS view | Reuse |
|-----------|----------|-------|
| 3.1 Welcome, 3.2 Create + kit, 3.3 Sign in, 3.5 Recovery | `WelcomeView`, `CreateAccountForm`, `SignInForm`, `RecoveryForm`, `EmergencyKitView` | shared; kit "Print" uses `UIPrintInteractionController`, "Save as text" uses `fileExporter` to Files (Q-N4-4); device name prefilled "iPhone"/"iPad" |
| 3.4 Lock | `LockView` | shared; `BrandMark` header with the brand gradient (brand.md §4); `.submitLabel(.go)`, focus on appear |
| 3.6–3.8 Sidebar, list, detail | `SidebarView`, `ItemListView`, `ItemRow`, `ItemDetailView`, `TotpView` | shared; 44 pt copy/reveal targets; swipe actions on rows (copy password, delete) |
| 3.9–3.11 Editor, SSH import, generator | `ItemEditorView`, `SshImportView`, `GeneratorView` | shared; SSH import by paste or `fileImporter`; generator as a sheet instead of a popover on iPhone |
| 3.12 Needs attention | `AttentionView`, `ConflictView` | shared |
| 3.13 Settings | `iOS/SettingsList.swift`: General (auto-lock, theme), **AutoFill** (status, open system settings, Quick fill toggle, §6.7), Security (password, Secret Key, Recovery Key, vault key, show Secret Key, remove account), Devices, Activity, About | the existing tab bodies become `Section`s; no SSH section, no export/restore |
| Revoked | `RevokedView` | shared; no export on iOS: it states how many changes were not synced (Q-N4-3) |

Rules carried over from native-apps §5: titles never leave the process (no `NSUserActivity`,
Spotlight, state restoration of item ids, Handoff); selection cleared on lock; concealed values
8 dots and `.privacySensitive()`. iOS additions:

- **Privacy cover**: when `scenePhase != .active`, `RootView` draws an opaque cover (brand mark on
  `--surface-0`) above everything, so the app switcher snapshot never shows vault content
  (design-principles §5); revealed values re-mask on the same change.
- **Master password fields** do not set `.textContentType(.password/.newPassword)` and disable
  autocorrection, so iOS does not offer to save the master password in another password manager
  or suggest a strong password there (manual check, §7.5).
- **Auto-lock** (R-IOS-6): `scenePhase == .background` → `BackgroundIdleSource.markBackground()`;
  `.active` → `markForeground()` + `AutoLock.checkNow()`. Device lock → `.screenLocked`. Settings
  offers Immediately, 1, **5**, 15, 60 minutes (Q-N4-2). iOS gives no system-wide idle time;
  the device's own auto-lock bounds an unattended phone (device lock → vault lock).
- **Sync**: the 60 s loop runs only while active; entering the background ends the loop after a
  `beginBackgroundTask` window for a push already in flight (idempotent, R-SYNC-5). Foreground
  start and `NWPathMonitor` trigger a sync, so the extension's cache is as fresh as the last time
  the app was open. No `BGAppRefreshTask` in V1.1 (Q-N4-5).

## 6. AutoFill extension (ADR 0022)

### 6.1 Flow

`CredentialProviderViewController` (UIKit, about 100 lines) only bridges system calls to
`AutoFillModel` and hosts `AutoFillView` in a `UIHostingController`:

| System call | Behaviour |
|-------------|-----------|
| `prepareCredentialList(for: [ASCredentialServiceIdentifier])` | model `.start(.list(services))` → unlock screen → matching list |
| `prepareOneTimeCodeCredentialList(for:)` | same, list limited to logins with TOTP; returns `ASOneTimeCodeCredential` with the current code |
| `provideCredentialWithoutUserInteraction(for: ASCredentialRequest)` | always `cancelRequest(withError: ASExtensionError(.userInteractionRequired))`: there is never an unlocked state to fill from (R-IOS-3) |
| `prepareInterfaceToProvideCredential(for:)` (after a Quick fill tap) | unlock screen → the identity's `recordIdentifier` (item id) → fill, no list |
| `prepareInterfaceForExtensionConfiguration()` | not offered (`ShowsConfigurationUI = NO`) |

`AutoFillModel` states: `checking` → `needsApp(reason)` | `locked` → `unlocking` → `choosing([Candidate],
showAll)` → `done`. On pick: `AutoFillSession.credential(id)` returns `(user, password)` →
`completeRequest(withSelectedCredential: ASPasswordCredential(...))`. Every exit (fill, cancel,
`needsApp`, error, `viewWillDisappear`, a newer request replacing this one) goes through one
`finish()` that calls `AutoFillSession.lock()` first. There is no `deinit` hook; if the process dies
the Rust core dies with it. A closed sheet during the unlock is handled by a lock generation in the
session (a core built by an unlock that a `lock()` overtook is wiped, not stored) and `finished`
checks in the model. iOS may reuse the extension process for the next request, so the
model and the session are created per request, never kept in a static.

### 6.2 What the extension reads

- `profile.json` and `sync.json` from `<group>/urkey/` through `ReadOnlyVaultStore` (wraps
  `FileVaultStore`; every write method throws `invalid: read-only`). `CoreActor.lock()` persists
  with `try?`, so the read-only store makes a lock a pure wipe. A test asserts zero writes after a
  full flow (`InMemoryVaultStore.writes`).
- `ask:<account_id>` from the shared Keychain group. It does **not** read the device seed (no
  network, no signing); the seed stays in the group only because one group serves app and
  extension (Q-N4-7).
- Nothing else: no `UserDefaults`, no settings (Quick fill is the app's business, §6.7).

### 6.3 Unlock, memory and time

- Password only in N4: the same `CoreActor.unlock(password:secretKey:)` the app uses (Argon2id
  64 MiB, t=3, crypto §4.2), on the actor's own queue, with "Unlocking…" progress. N5 adds
  "Unlock with Face ID" ahead of the field (ADR 0021 kind 0x08); the model already has a
  `UnlockMethod` enum with one case so N5 only adds a case.
- **Memory guard**: before calling Argon2id the session asks `MemoryProbe`; if fewer than
  **`m_kib` × 1024 + 32 MiB** are available, `m_kib` being the account's own Argon2id memory cost
  read from the cached account state (`kdf_params`, crypto §4.2), and never fewer than
  **96 MiB** (the 64 MiB default + core + UI margin), it does not try, and shows "Open UrKey to
  unlock." instead of being killed mid-unlock by the system. (Security review fix: a fixed 96 MiB
  was too little for an account with a larger cost; accepted costs go up to 1 GiB.)
  Apple does not document the extension's limit; the owner measures it on a device (new item
  O-23, like O-4). If the limit turns out too low, ADR 0022's fallback applies: biometric only
  (N5), password unlock in the app.
- The extension has no fixed time budget while its sheet is shown; unlock time is the device's
  Argon2id time (target ≤ 2 s, crypto §4.2).
- The derived keys and the VMK live only in the Rust `Core`; `lock()` wipes them (`Zeroizing`).
  Swift copies: the password `SecretBytes` (wiped on release), the revealed password `String`
  handed to `ASPasswordCredential` (not wipeable, same limit as native-apps §1.4).

### 6.4 What it shows

`Core::autofill_candidates` returns, for Login items only: `id`, `title`, `username`, `host`,
`rank`, `has_totp`; ranked `Exact` first, then `SameSite`, then title. Rows show title, username
and host (no favicon, design-principles §3.3). Below the matches, **Show all logins** opens a
search over every login (`CoreActor.search`), user-initiated; picking a non-matching login shows
one confirmation: "This login is for github.com, not example.net. Fill anyway?" (anti-phishing;
Q-N4-1). Both hosts are normalised by `domain::display_host` (lower case, punycode so a look-alike
alphabet shows as `xn--…`, no userinfo, port or trailing dot) and a host below its registrable
domain adds "(site example.net)", so two different hosts never read the same. A Quick fill item that
is not among the candidates for the requested sites goes through the same confirmation. No list, no titles before unlock.

### 6.5 Security rules

1. Never writes: no file, no Keychain item, no `UserDefaults`, no clipboard, no identity store.
2. Nothing decrypted is persisted or logged; `scripts/apple.sh lint` covers `UrkeyAutoFill/`; errors
   carry codes only (`UrkeyError`); one message for any unlock failure (crypto §10).
3. No unlocked state survives a request (§6.1); a second request always asks again (R-IOS-3).
4. No network (no `URLSession` in the extension; the entitlement set has no extra network keys).
5. `APPLICATION_EXTENSION_API_ONLY = YES`; UrkeyKit and UrkeyAppModel stay extension-safe.
6. The app's lock state is irrelevant: an unlocked app does not unlock the extension.

### 6.6 States where it cannot fill

| Condition (checked before showing a password field) | Text shown (with a Cancel button) |
|-----------|-------|
| no `profile.json` / group container unavailable | "Set up UrKey in the app first." |
| `profile.revoked` | "This device was removed from your account." |
| `needsSecretKey` or `ask:` missing | "Open UrKey and enter your Secret Key." |
| `pendingAccount != nil` (vault key changed elsewhere) | "Your vault key changed on another device. Open UrKey to unlock." |
| `account == nil` (never fetched) | "Open UrKey once to finish setup." |
| memory guard (§6.3) | "Open UrKey to unlock." |
| no matches | "No saved login for example.net. Open UrKey to sync." plus **Show all logins** |

A credential provider cannot launch its containing app, so these screens tell the user what to do
instead of offering a button.

### 6.7 Quick fill (`ASCredentialIdentityStore`), off by default

- **Writer is the app**, not the extension: only the unlocked app can know usernames and domains.
  After each unlock, sync and edit (debounced 2 s), when Quick fill is on and
  `ASCredentialIdentityStore.shared.state().isEnabled`, the app calls `replaceCredentialIdentities`
  with `ASPasswordCredentialIdentity(serviceIdentifier: .domain(host), user: username,
  recordIdentifier: itemId)` from `Core::credential_identities()` — per R-IOS-4 exactly service,
  username and item id; no password, TOTP secret, title, notes or tags. Items without a username
  or URL are skipped. `CredentialIdentityPlanner` builds the list; protocol `CredentialIdentityWriting`
  (live: `ASCredentialIdentityStore`, app target, `#if os(iOS)`) does the write.
- Turning it off, sign-out, remove account, revocation and recovery call
  `removeAllCredentialIdentities()`.
- The Settings text says it plainly: "Quick fill shows your usernames above the keyboard. To do
  that, UrKey gives iOS the website and username of each login. iOS stores them outside your
  encrypted vault. Passwords stay encrypted."
- **Trade-off**: with Quick fill on, iOS can offer the right username in the keyboard bar with one
  tap (then the extension still asks for unlock). The cost is a plaintext list of sites and
  usernames on the device, which the zero-knowledge model otherwise never creates (threat model:
  device-local only, not the server). With it off (default), the user taps the key icon and the
  extension matches on demand after unlock, so nothing about the vault is visible before unlock.
  Matching on demand is always eTLD+1 / exact host, never fuzzy on titles (ADR 0022). R-IOS-4
  says "the extension only writes"; this design has the extension write nothing and the app write
  only the allowed fields, which meets the requirement more strictly (recorded as a clarification).

### 6.8 One-time codes

Where `prepareOneTimeCodeCredentialList` is called (iOS 18+), the list holds matching logins with
TOTP; the pick returns `ASOneTimeCodeCredential(code:)` from `CoreActor.totp(id, at: now)`. The
TOTP secret never leaves Rust. Quick fill does not register one-time-code identities (Q-N4-1).

## 7. Testing (assertions on elements and models; screenshots only of the safe kinds, see CLAUDE.md "UI verification")

1. **Rust**: `domain.rs` against the PSL project's own test cases (`test_psl.txt`, checked in next
   to the list), IP literals, trailing dots, upper case, `www.` vs apex, wildcard and exception
   rules; `autofill_candidates` ranking and Login-only filter; `credential_identities` contains no
   concealed field (JSON keys asserted). `cargo test`, clippy.
2. **UrkeyKit** (`swift test` + iOS simulator, real Core with fast KDF, fakes):
   `AutoFillSession`: unlock → candidates → credential → lock, zero store writes, every §6.6 row,
   memory guard via `FakeMemoryProbe`, a second session after `lock()` is locked;
   `BackgroundIdleSource` and `AutoLock.checkNow()` with `ManualClock`; `UIPasteboardAdapter` on a
   uniquely named `UIPasteboard` (simulator only): `.localOnly` and expiry set, `changeCount`
   returned; `CredentialIdentityPlanner`: exactly `(domain, username, recordId)` per eligible
   login (R-IOS-4 evidence); `Profile.revoked` decodes old files as `false`.
3. **UrkeyAppModel**: `AutoFillModel` transitions; `finish()` locks on every exit path (fill,
   cancel, error, disappear); password field emptied after submit; the Quick fill toggle calls
   `removeAll` when switched off; iOS auto-lock settings.
4. **App-hosted on the iOS simulator** (`UrkeyTests`): `KeychainHostedTests` now run (attributes
   `WhenUnlockedThisDeviceOnly`, not synchronizable: the R-MAC-2 evidence native-apps §8.3
   asked for); group container round trip; the live `CredentialIdentityWriting` adapter on the
   simulator (write, replace, remove all; reads back via `ASCredentialIdentityStore` where the API
   allows).
5. **XCUITest on the iOS simulator** (`uitest --ios`, elements and accessibility identifiers
   only, attachments off): create → kit → lock → unlock; add login with generator → reveal → copy
   (toast text) → search → edit → delete; background auto-lock (`XCUIDevice.shared.press(.home)`,
   `-UrkeyAutoLockSeconds 3`, `app.activate()`, lock field exists); Settings shows no export and no
   SSH section. The extension sheet is not driven by UI tests (enabling a provider needs the
   Settings app and Safari; too brittle headless).
6. **Manual (owner, device with O-18)**: enable UrKey in AutoFill settings; fill in Safari and one
   app; one-time code fill; Quick fill on/off; extension memory and unlock time (O-23); no offer to
   save the master password; app switcher shows the cover; device lock locks.

## 8. Work breakdown

| # | Task | Files | Done when |
|---|------|-------|-----------|
| N4.1 ✅ | **Multiplatform target + iOS shell**: `Urkey` builds for the simulator; `Shared/` folder; `#if os` splits; iOS Info.plist/entitlements/xcconfig; `apple.sh ios`, lint scope, attachments off; verify simulator group sharing (§4.3) | `Urkey.xcodeproj`, `Config/*`, `apps/apple/Shared/*`, `apps/apple/Urkey/**`, `scripts/apple.sh` | `apple.sh app` (macOS) and `apple.sh ios` build; macOS `uitest` still green; app-hosted Keychain + group-container tests pass on the simulator (or the fallback is recorded) |
| N4.2 ✅ | **iOS adapters in UrkeyKit**: `UIPasteboardAdapter`, `BackgroundIdleSource`, `ForwardedLockEvents`, `AutoLock.checkNow()`, `LockReason.background`, `Profile.revoked`, `platform: "ios-app"` | `UrkeyKit/Sources/UrkeyKit/{Clipboard,Lock,Storage}/*` + tests | §7.2 adapter rows green on macOS and the simulator<br>**Done as (2026-11-28):** `UIPasteboardAdapter` (`#if os(iOS)`, `.localOnly`, 90 s `expirationDate`, `options(now:)` unit-tested), `BackgroundIdleSource` (`Lock/BackgroundLockSources.swift`; injected clock; `markBackground()`/`markForeground()`), `ForwardedLockEvents` (multi-subscriber `AsyncStream`, `send(_:)`), `AutoLock.checkNow()`, `IdleSource.lockReason(minutes:)` (default `.idle`; the background source answers `.background`), `LockReason.background(minutes:)` (0 = Immediately; text in `Shared/Messages.swift`), `Profile.revoked` (absent decodes as `false`, version stays 1; set and written by `VaultSession.handleRevoked()`), `ios-app` set in `AppBootstrap` through `UrkeyEnvironment.platform` (header and device record; macOS default unchanged), iOS auto-lock choices `SettingsModel.iOSAutoLockChoices` (0, 1, 5, 15, 60; default 5) next to the unchanged Mac list, `AppModel.checkAutoLockNow()`. `Urkey/iOS/IOSLockWiring.swift` + `UrkeyApp-iOS.swift` forward `scenePhase` and `protectedDataWillBecomeUnavailableNotification` (not in UrkeyKit); `ShellPasteboard` is deleted. **N4.4 Swift wrappers done:** `CoreActor.autofillCandidates(_:)` / `credentialIdentities()` with `AutofillCandidate` (`rank: exact|same_site`) and `CredentialIdentity` models and decode tests.<br>**Deviations:** (1) `BackgroundIdleSource` returns a negative value while the app is in the foreground (documented on `IdleSource`), not `0`, so "Immediately" (threshold 0) never locks an app in use; on return it reports the time away once so `checkNow()` locks at once. (2) `markBackground()` does not lock by itself: the app calls `checkNow()` right after it (an `IdleSource` cannot call `AutoLock`). (3) The `LockReason` message test is app-hosted (`UrkeyTests/MessagesHostedTests.swift`), since `Messages` lives in the app target. |
| N4.3 | **iOS screens**: navigation (§5.1), onboarding, lock, vault, detail, editor, generator, SSH import, attention, Settings list, privacy cover, bootstrap; three iOS UI tests | `Urkey/iOS/*`, shared views, `UrkeyUITests/iOS/*`, `scripts/apple.sh` | `apple.sh uitest --ios` green (§7.5)<br>**Done as (2026-11-28):** `Urkey/iOS/IOSVaultView.swift` is the iOS `VaultView`: one `NavigationSplitView` (sidebar, list, detail) with `preferredCompactColumn`, so iPad shows the columns and iPhone is a stack that opens on the list; sidebar rows are buttons (not a selection) so the filter already chosen still opens the list; going back closes the item or editor (`onChange(of: column)`), and `\.popToList` (new `NavigationActions.swift`) returns to the list after Delete or Cancel. The list has Lock (⌘L), Sort, Needs attention, Settings; **New** is a toolbar menu on iPad and a floating button on iPhone (⌘N on Login); rows have swipe Delete and Edit; search is pinned in the navigation bar. `iOS/SettingsList.swift` (sheet from the sidebar row or the gear) pushes the existing General, Security, Devices, Activity and About pages (no SSH page, no export or restore); `SettingsView` (tabs) is now macOS-only. `iOS/PrivacyCover.swift` shows an opaque window above everything (so also above sheets) while `scenePhase != .active`, and revealed values are hidden on the same change. Shared views became platform-neutral with helpers in `Shared/Theme.swift` (`dialogWidth`, `touchTarget`, `plainTextEntry`, `submitsOnReturn`, `adaptiveSheet`): lock screen focuses the password and submits with Go; Emergency Kit has Print (`UIPrintInteractionController`) and Save to Files (`fileExporter`), no share sheet; SSH import has paste or a Files picker; the generator is a sheet on iPhone; needs-attention stacks vertically on iPhone. `UrkeyUITests` is multiplatform (the 4 Mac tests under `#if os(macOS)`); `UrkeyUITests/iOS/IOSUITests.swift` has 3 tests (create → kit → Settings has no SSH/export → lock → unlock; add login with the generator → reveal → copy → search → edit → delete; background auto-lock with `-UrkeyAutoLockSeconds 3`). `scripts/apple.sh uitest --ios` runs them on an iPhone simulator against the local Worker (result bundle `target/apple/uitest-ios.xcresult`; `URKEY_UITEST_ONLY=UrkeyUITests/IOSUITests/<test>` narrows a run).<br>**Deviations:** (1) Settings is a sheet over the vault, not a pushed page of the split view (a push inside the sidebar column fights the selection). (2) The privacy cover is a `UIWindow` instead of an overlay in `RootView`, so sheets are covered too. (3) Swipe actions are Delete and Edit, not "copy password": copying needs the decrypted item, which the list model does not open. (4) ⌘F (focus search) is not wired. (5) `simulator_id` now skips the foldable "iPhone Duo" simulator (its closed outer screen is not a phone layout and broke the tests). (6) In the iOS 27 toolbar the back button is `BackButton`, not in `navigationBars`; the tests use that identifier. (7) The kit "Save to Files" / "Print" dialogs are not driven by UI tests (system UI).|
| N4.4 | **Domain matching in Rust**: PSL file + tests, `match_rank`, `autofill_candidates`, `credential_identities`, `apple-ffi` + `CoreActor` wrappers | `crates/vault-core/src/domain.rs`, `crates/vault-core/data/*`, `crates/client-core/src/lib.rs`, `crates/apple-ffi/src/lib.rs`, `UrkeyKit/Core/CoreActor.swift` | `cargo test`, clippy, `cargo deny` and `scripts/dev.sh check` green; Swift decode test<br>**Done as (Rust part, 2026-11-28; Swift `CoreActor` wrappers and decode test pending N4.1):** `vault-core::domain` (`registrable_domain`, `match_rank`, `host_of_url`; PSL pinned 2026-11-26 commit `88b076a`, rules matched on punycode, normal/wildcard/exception rules, ICANN and private sections; official `test_psl.txt` vectors embedded), `Core::autofill_candidates(services_json)` (strings or `{kind: domain\|url, value}`; returns `[{id,title,username,rank: exact\|same_site,host}]`) and `Core::credential_identities()` (`[{id,hosts,username}]`, logins with username and URL only), both `locked` when locked; exposed in `apple-ffi` with the same names. |
| N4.5 ✅ | **Extension**: `UrkeyAutoFill` target, `ReadOnlyVaultStore`, `AutoFillSession`, `MemoryProbe`, `AutoFillModel`, controller + `AutoFillView`, §6.6 states, one-time codes | `UrkeyAutoFill/*`, `Config/UrkeyAutoFill*`, `UrkeyKit/Sources/UrkeyKit/AutoFill/*`, `UrkeyAppModel/AutoFillModel.swift` + tests | §7.2/§7.3 extension rows green; `apple.sh ios` builds and embeds the appex |<br>**Done as (2026-11-28):** new target `UrkeyAutoFill` (app extension, `dev.urkey.app.autofill`, folder `apps/apple/UrkeyAutoFill/`, `APPLICATION_EXTENSION_API_ONLY = YES`, links `UrkeyKit` + `UrkeyAppModel`, also compiles `Shared/`); `Urkey` embeds it through an "Embed Foundation Extensions" phase and a target dependency that both carry `platformFilter = ios`, so the macOS build is unchanged. `Config/UrkeyAutoFill.entitlements` (AutoFill provider + the same two groups) and `Config/UrkeyAutoFill-Info.plist` (`NSExtension` point, principal class, `ProvidesPasswords`/`ProvidesOneTimeCodes` YES, `ShowsConfigurationUI` NO, `URKEY_KEYCHAIN_GROUP`/`URKEY_APP_GROUP`; no API origin and no ATS). UrkeyKit `AutoFill/`: `ReadOnlyVaultStore` (every write throws `UrkeyError.invalid("read-only")`), `MemoryProbe` + `LiveMemoryProbe` (`os_proc_available_memory()` on iOS, unlimited elsewhere), `AutoFillSession` (actor; wraps the store read-only itself; fresh `CoreActor` per unlock; reads only `ask:<account>`, never the device seed; checks §6.6 in the table's order and refuses below 96 MiB before Argon2id; every unlock failure other than a refusal is `couldNotUnlock`; `lock()` wipes and drops the core), `AutoFillProviding` (what the model needs), `AutoFillService`/`AutoFillChoice`/`AutoFillCredential` (empty mirror)/`AutoFillRefusal`. `UrkeyAppModel/AutoFillModel.swift`: states `checking → needsApp(reason) | locked → unlocking → choosing(list, showAll) → done`, requests `passwords`, `oneTimeCodes`, `quickFill(recordId)`, the "Show all logins" search, the mismatch confirmation ("This login is for github.com, not example.net. Fill anyway?"), one `finish()` that locks and clears first, then calls `AutoFillCompletion` once; the model holds its completion weakly. `UrkeyAutoFill/CredentialProviderViewController` bridges `prepareCredentialList(for:)`, `prepareOneTimeCodeCredentialList(for:)`, `prepareInterfaceToProvideCredential(for:)` (Quick fill record id) and answers `provideCredentialWithoutUserInteraction(for:)` with `userInteractionRequired`; `AutoFillView` (brand `Theme`, accessibility identifiers `autofill.*`) and `ExtensionBootstrap`; `AutoFillRefusal.message` is in `Shared/Messages.swift`; the `BrandMark` image set is copied into the extension's own asset catalog.<br>**Tests:** `AutoFillSessionTests` (12, real core, fast KDF: read-only store, zero writes incl. a `FileVaultStore` whose files are byte-for-byte unchanged, locked second session, every refusal, low memory at 95 vs 96 MiB, device seed never read, uniform unlock error, ranking, show-all, one-time code RFC 6238 value), `AutoFillModelTests` (16: states, uniform error, mismatch confirmation, every exit locks first and completes once, one-time code returns only the code, Quick fill), and app-hosted `AutoFillExtensionHostedTests` on the simulator (the appex is embedded with the expected Info.plist keys and no server keys; the session reads a profile from the shared App Group container and the Secret Key from the shared Keychain group as separate stores).<br>**Deviations / limits:** (1) The extension cannot be exercised in the system AutoFill UI headlessly (enabling it needs Settings and Safari), so the `ASCredentialProviderViewController` bridge, the hosted SwiftUI sheet and the real system hand-over (`completeRequest`, one-time code completion) are verified by building and embedding only; the owner's device checks (§7.6) cover them. (2) `AutoFillChoice` has `hasTotp`: `Core::autofill_candidates` does not return it, so the session intersects with `listItems()` for the one-time-code list. (3) Unlock failures other than a §6.6 refusal all map to `couldNotUnlock`, including a corrupt cache file. (4) No `deinit` hook: if the process dies without `viewWillDisappear`, the Rust core is dropped with it; `viewWillDisappear` cancels through `finish()`. (5) Passkey list and `ShowsConfigurationUI` are not implemented (out of scope). (6) The 96 MiB guard and the Argon2id time in the extension are unmeasured until O-23.<br>**Security review fixes (2026-11-28):** (1) Closing the sheet during the unlock no longer leaves an unlocked core: `AutoFillSession` has a lock generation (an unlock overtaken by `lock()` wipes its fresh core and throws `locked`), `AutoFillModel` checks `finished` after every await and locks again. (2) The memory guard now needs the account's `m_kib` × 1024 + 32 MiB (minimum 96 MiB), §6.3. (3) Quick fill fills only an item among the candidates for the requested sites, else asks ("Fill anyway?"); `ASOneTimeCodeCredentialIdentity` maps to `quickFillOneTimeCode` (a code, never a password). (4) The prompt shows `domain::display_host` (new, exposed as `display_host`/`display_site` through client-core and apple-ffi) for both sides plus the registrable domain; login `host` in item summaries uses it too. (5) A request that replaces a running one calls `abandon()` on the old model (lock, no answer to the system); the "deinit" claim in §6.1 was removed. (6) `vault_core::domain`: a host with a numeric final label (`127.1`, `0x7f.0.0.1`, `2130706433`) is an IP literal (exact match only); only one trailing dot is stripped.
| N4.6 ✅ | **Quick fill**: planner, writer adapter, Settings › AutoFill (status, `ASSettingsHelper.openCredentialProviderAppSettings()`), remove-all on off/sign-out/revoke/recovery | `UrkeyKit/Sources/UrkeyKit/AutoFill/*`, `Urkey/iOS/*`, `UrkeyAppModel/SettingsModels.swift` + tests | planner and model tests green; app-hosted writer test green on the simulator<br>**Done as (2026-11-28):** `CredentialIdentityPlanner` (UrkeyKit `AutoFill/`, pure; input `[CredentialIdentity]`, output `PlannedIdentity{host, username, recordIdentifier}`; lowercases hosts, skips empty host or username, dedupes host+username keeping the first, cap 2000) and `CredentialIdentityStoring` (`state()`, `replaceAll`, `removeAll`); the live adapter `Urkey/iOS/SystemIdentityStore.swift` (`ASCredentialIdentityStore`, `#if os(iOS)`, not in UrkeyKit). `QuickFillCoordinator` (UrkeyAppModel, owned by `AppModel.quickFill`, `nil` without a store) serialises all operations; `removeAll()` bumps a generation so a queued or in-flight refresh never writes after it; refresh runs after unlock, after each synced cycle and after the debounced edit sync, only while `SettingsStore.autoFillQuickFill` (default off, `UserDefaults` key `autoFillQuickFill`) is on and the system state is not disabled (disabled removes all); an unchanged list is not rewritten; store failures are recorded (`lastOperationFailed`), never thrown, and a failed removal is retried at the next refresh. `removeAll()` is called on turn-off, `signOut`, `removeLocalAccount`, `deviceWasRevoked`, `OnboardingModel.beginRecovery` (also when Quick fill is off). `VaultData.credentialIdentities()` added. `AutoFillSettingsModel` + `iOS/SettingsList.swift` `AutoFillTab` (identifiers `settings.autofill`, `.status`, `.guidance`, `.openSettings`, `.quickfill`, `.explanation`; the button calls `ASSettingsHelper.openCredentialProviderAppSettings()`; status refreshed on appear and on returning to the app). Threat-model entry T-30. Tests: `CredentialIdentityPlannerTests` (5), `QuickFillTests` (15).<br>**Deviations:** (1) Identities without a username are skipped (not registered with an empty user), as §6.7 says. (2) UI test mode (`UrkeyTestMode`) uses no system store, so UI tests never touch the simulator's real identity store. (3) Locking does not remove identities (Quick fill needs them while locked). (4) `ASSettingsHelper` failure is ignored silently. (5) Recovery start removal runs before form validation. (6) The live adapter is verified by building only; the `ASCredentialIdentityStore` calls need a device/Settings enablement (owner rows §7.6) |
| N4.7 | **Wrap-up**: docs (`overview.md`, `data-model.md` §4.3 for the group container and `Profile.revoked`, threat model note for Quick fill, `CLAUDE.md` commands, manual checklist §8 for iOS), `PROGRESS.md` (R-IOS-1/2/3/4/6 evidence, O-23) | docs | `scripts/dev.sh check` and `scripts/apple.sh test` green; owner rows listed |

**N4.1 done as** (2026-11-28): `Urkey`, `UrkeyTests` are multiplatform (`SDKROOT = auto`, macOS + iOS/simulator; the project file is still generated from a script, `Shared/` is a second synchronized group of the `Urkey` target). `Theme`, `ItemPresentation`, `Messages` moved to `apps/apple/Shared/`; `Color.adaptive` uses `UIColor`/`NSColor` behind `#if`; `DeviceWord.name` ("Mac"/"iPhone"/"iPad") replaces the hard-coded "this Mac" in `Messages` and the views. `SSHPrompt`, the SSH tab, `NSSavePanel`/`NSOpenPanel` uses, the Backup section, the `Settings` scene and the Vault menu are `#if os(macOS)`; on iOS the revoked screen has no export (Q-N4-3). The iOS shell is `Urkey/iOS/UrkeyApp-iOS.swift` (a `WindowGroup` over the same `RootView`) plus `Urkey/iOS/ShellPasteboard.swift`; `Config/Urkey-iOS.entitlements`, `Config/Urkey-iOS-Info.plist`, `Base.xcconfig`/`Local.xcconfig.example` lines and the 1024 px AppIcon entry are added. `scripts/apple.sh ios [--debug]` builds for a simulator into `target/apple/DerivedData-Urkey-iOS` and runs the app-hosted `UrkeyTests` there; `lint` scans `Urkey`, `Shared`, `UrkeyAutoFill`; the scheme test action has `systemAttachmentLifetime = keepNever`.

- **§4.3 assumption verified**: on the iOS simulator an ad-hoc build gets the Keychain access group and App Group from its entitlements with no team id. `SharedContainerHostedTests` (app-hosted, simulator) write a Keychain item with `kSecAttrAccessGroup`, read it back and see the group in its attributes, check that an un-entitled group is refused, and write and read a file and a `FileVaultStore` in `containerURL(forSecurityApplicationGroupIdentifier:)`. They pass, so Q-N4-8's default holds: the extension can share both on the simulator. In the simulator `$(AppIdentifierPrefix)` expands to `FAKETEAMID.` (so the group is `FAKETEAMID.dev.urkey.shared`); the tests read the group from Info.plist, never hard-code it. The `KeychainHostedTests` that were skipped without a team id now run and pass on the simulator (R-MAC-2 attribute evidence, native-apps §8.3); the new tests skip on macOS without a team id.
- **Deviations**: (1) `UrkeyUITests` stays macOS-only for now (its sources use AppKit); it becomes multiplatform in N4.3 with `UrkeyUITests/iOS/`. (2) The iOS shell has no Settings screen and `NoIdleSource`/`NoLockEvents` for auto-lock; `ShellPasteboard` (local only, 90 s expiry) stands in until N4.2's `UIPasteboardAdapter` replaces it. (3) `Messages` properties are `@MainActor` (the device word comes from `UIDevice`); every use is in a view. (4) The macOS `SidebarView` list selection now uses an optional binding that ignores `nil` (iOS has no non-optional `List(selection:)`). (5) `INFOPLIST_FILE[sdk=iphone*]` is set on the target in the project file rather than in `Base.xcconfig` (target settings outrank xcconfig); `CODE_SIGN_ENTITLEMENTS[sdk=iphone*]` is in `Base.xcconfig`, and `Local.xcconfig.example` scopes the macOS team entitlements to `[sdk=macosx*]`. (6) `scripts/apple.sh ios` picks the first available iPhone simulator like `test` does.

Each task: `scripts/apple.sh test` (+ `uitest` for UI tasks), `scripts/dev.sh check` when Rust or
web changes, test data only.

## 9. Questions for the owner (default in bold; I proceed with it unless you object)

- **Q-N4-1** Extension list: **matching logins first, plus a user-initiated "Show all logins" search
  with a confirmation when the pick does not match the site**; Quick fill registers passwords only,
  not one-time codes. Alternative: matches only (no way to fill a login saved under another domain).
- **Q-N4-2** iOS auto-lock choices: **Immediately, 1, 5, 15, 60 min, default 5 min**, measured from
  going to the background; device lock always locks; no in-app idle timer.
- **Q-N4-3** Export and restore on iOS: **neither, including the revoked screen** (strict R-IOS-1);
  the revoked screen states that unsynced changes will be lost. Alternative: allow the encrypted
  export only on the revoked screen.
- **Q-N4-4** Emergency Kit on iOS: **Print and Save to Files**, no share sheet (keeps the kit out of
  messaging and cloud share targets by default).
- **Q-N4-5** Background sync: **none in V1.1** (only a `beginBackgroundTask` to finish a push); the
  extension sees what the app last synced (ADR 0022).
- **Q-N4-6** Public suffix list: **own small matcher over the pinned PSL file, no new crate**; the
  data file is MPL-2.0 (recorded in the licence notes; `cargo deny` does not see data files).
  Internationalised hosts: **ASCII comparison only** (punycode as given); Unicode item hosts only
  appear under "Show all logins".
- **Q-N4-7** Keychain scope: **one shared group for app and extension** (ADR 0021 names it); the
  extension reads only `ask:`. Alternative: keep the device seed in an app-only group (more config,
  small gain: the seed alone cannot decrypt anything).
- **Q-N4-8** Simulator without a team id: **use the shared groups on the simulator ad hoc if N4.1
  proves it works**; otherwise extension coverage is unit/model level until O-18.

## 10. Risks

| Risk | Mitigation |
|------|-----------|
| Argon2id 64 MiB exceeds the extension's undocumented memory limit | memory guard (§6.3) fails cleanly; O-23 device measurement before release; ADR 0022 fallback (biometric only, N5) |
| The Rust static library is linked twice (app + appex), larger download and more extension memory | measure in N4.5; if needed, a shared dynamic `UrkeyFFI` framework (no API change) |
| Stale cache in the extension (item added elsewhere, app not opened) | stated in the "no matches" text ("Open UrKey to sync"); ADR 0022 accepts it |
| Quick fill leaks sites and usernames to iOS storage | off by default, explicit text, cleared on every sign-out path (§6.7) |
| User fills a login on a look-alike site via "Show all" | mismatch confirmation names both domains; matching never fuzzy |
| Swift `String` copies of the revealed password and the SecureField text are not wiped | short lifetimes, process usually ends after the sheet; same documented limit as native-apps §1.4 |
| Simulator may not honour group entitlements without a team id | N4.1 checks first; fallback in §4.3 |
| Universal Clipboard / clipboard history on iOS | `.localOnly` + 90 s expiration; no concealed type exists on iOS (toast help says so) |
| A hand-edited multiplatform `project.pbxproj` breaks the macOS build | N4.1 keeps macOS `uitest` as its gate; `xcodebuild -list` smoke check |
| System-API names for one-time codes and provider settings vary by iOS version | minimum iOS 26 has all of them; checked at compile time in N4.5/N4.6 |
