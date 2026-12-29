# N5 design: biometric unlock on Apple devices (R-MAC-3, R-IOS-5, ADR 0021)

Status: **design, written 2026-11-28 for V1.1 stage N5.** Binding inputs: ADR 0021 (accepted), crypto
spec §4.4, §5.2, §6.1, §8.4, §10 (amendment approved 2026-11-27, O-16), threat model T-29, ADR 0022
(AutoFill), `native-apps.md`, `ios-app.md` (§6.3, §6.5, §6.6). Where this document narrows or
clarifies the amendment, the item is marked **[spec clarification]** and is listed in §8 for the
owner; nothing here changes the container format, a key, or an algorithm.

Not in scope: the Touch ID presence check for SSH signing (`ssh-confirm.md`, `TouchIDCheck` in
`apps/apple/Urkey/SSHPrompt.swift`). That check confirms a person is present; it releases no key
and stays as it is. Web and CLI: unchanged. They reject kind 0x08 like any kind they do not use.

## 1. What the amendment specifies (summary, normative text is the crypto spec)

| Element | Value |
|---------|-------|
| Key | `BUK ← RAND(32)`, OS CSPRNG. Used only to wrap the VMK in kind 0x08 (§4.4). |
| Container | `UK ‖ 0x01 ‖ kind 0x08 ‖ alg 0x01 (XChaCha20-Poly1305) ‖ key_ref = vmk_id ‖ nonce(24) ‖ ct ‖ tag` |
| AAD | `header_without_nonce ‖ account_id ‖ LP(device_id) ‖ kdf_salt` (§5.2), rebuilt by the reader from trusted local state, never from the blob |
| Plaintext | `VMK (32) ‖ u64be(not_after_unix_s) ‖ u64be(boot_time_unix_s)`, exactly 48 bytes |
| `not_after` | time of the password unlock + 14 days (1 209 600 s) |
| `boot_time` | system boot time at sealing (seconds) |
| Open checks | kind/alg/`key_ref` = current `vmk_id`, tag, plaintext length 48, `now ≤ not_after`, `boot_time` = current boot time. Any failure: one `DecryptError` (§10). |
| Storage | wrap: local cache only, never uploaded or synced. `BUK`: Keychain, `WhenPasscodeSetThisDeviceOnly` + `.biometryCurrentSet`. |
| Session | holds `VMK` only, never `U`, `KEK_unlock` or `auth_sk`. Step-up (§7.8) and export need the password. |
| Versioning | `format_ver` 0x01 unchanged; kind 0x08 is new; a different wrapping (for example Secure Enclave ECIES, ADR 0021 alternatives) would be a new `alg` id by ADR. |

The wrap goes stale by construction when the password or the Secret Key changes (new `kdf_salt`,
§7.5/§7.6), when the VMK rotates (`key_ref`) and on another device (`device_id` in the AAD).

## 2. Rust API (opaque handles, no raw keys over the FFI)

### 2.1 `crypto-core`
- `secret.rs`: `secret_bytes!(BiometricUnlockKey, 32)` (Zeroize, ZeroizeOnDrop, no `Clone`, no
  `Debug`/`Display`); add it to the `assert_not_debug!` list in `no_debug.rs`.
- `container.rs`: `Kind::LocalBiometricVmkWrap = 0x08` (alg XChaCha20-Poly1305 in `Kind::alg`,
  `from_byte`), `Context::LocalBiometricVmkWrap { account_id, device_id, vmk_id, kdf_salt }` with
  `key_ref = vmk_id` and `context_bytes = account_id ‖ push_lp(device_id) ‖ kdf_salt`.
- Typed functions next to `wrap_vmk_unlock`:
  ```rust
  pub fn wrap_vmk_biometric(buk: &BiometricUnlockKey, vmk: &VaultMasterKey, account_id: AccountId,
      device_id: DeviceId, vmk_id: VmkId, kdf_salt: KdfSalt, not_after: u64, boot_time: u64)
      -> Result<Vec<u8>>;           // plaintext built in a Zeroizing<[u8; 48]>
  pub fn unwrap_vmk_biometric(buk: &BiometricUnlockKey, wrap: &[u8], account_id: AccountId,
      device_id: DeviceId, vmk_id: VmkId, kdf_salt: KdfSalt) -> Result<BiometricWrapContents>;
  pub struct BiometricWrapContents { /* private fields */ }
  impl BiometricWrapContents {
      /// The only release path: enforces now <= not_after, the rollback rule and boot time.
      pub fn into_vmk_checked(self, now: u64, boot_time: u64) -> Result<VaultMasterKey>;
  }
  pub const BIOMETRIC_RETENTION_SECS: u64; pub const BIOMETRIC_CLOCK_SKEW_SECS: u64;
  ```
  `BiometricWrapContents` holds the VMK: no `Debug`, listed in `assert_not_debug!`. A plaintext that
  is not exactly 48 bytes is `CryptoError::Decrypt`. The time and boot policy is enforced by `into_vmk_checked` (review finding M1: the fields are
  private, so no caller can use an authentic-but-expired wrap by skipping the check; crypto-core
  takes `now` and the boot time as plain integers and still has no clock). Test-only accessors
  (`test-vectors` feature) let the vectors show a valid container whose policy check fails.
- Fuzz: `fuzz/fuzz_targets/open_container.rs` also tries `unwrap_vmk_biometric`.

### 2.2 `vault-core` and `client-core`
- `vault-core::account`: `open_biometric(material, device_id, buk, wrap, now, boot_time) ->
  Result<VaultKey>`: calls `unwrap_vmk_biometric` with `material.account_id`, `material.vmk_id`,
  `material.kdf_salt`, then checks `now ≤ not_after` and `boot_time == stored`; every failure is the
  one decrypt error. `seal_biometric(vault, material, device_id, buk, now, boot_time)` computes
  `not_after = now + 14 d` (checked add). `vault_core::account::Unlocked` is **not** changed (the CLI
  keeps using it).
- `client-core::Core`: the unlocked state becomes
  `enum Session { Full(Unlocked), VaultOnly(VaultKey) }`. `vault()` serves both; everything that
  needs `auth_sk` or the Secret Key (`stepup_request`, `prepare_password_change`,
  `prepare_secret_key_rotation`, `prepare_recovery_key`, `prepare_rekey`, `export_vault`,
  `secret_key_text`) returns the new non-secret code **`password_required`** in a `VaultOnly`
  session. `lock()` drops either. New methods:
  - `seal_biometric(&self, now_unix: u64, boot_time_unix: u64) -> Result<BiometricSeal { wrap, unlock_key }>`
    (**as built, a deviation from the first draft that had the platform draw `BUK` and pass it in**):
    only in a `Full` session (ADR 0021: right after a password unlock); the core draws the new `BUK`
    from the OS CSPRNG and returns it **once** with the wrap (ciphertext), for the platform to put in
    its biometry-gated store and wipe. One fewer secret copy on the Swift side; the unlock path is unchanged.
  - `unlock_biometric(&mut self, buk: Vec<u8>, wrap: Vec<u8>, now_unix: u64, boot_time_unix: u64)
    -> Result<()>`: uses only the cached account state and the core's own `device_id`; on success a
    `VaultOnly` session, `secret_key` stays `None`.
  - `has_password_session(&self) -> bool` (also in `status()` as `"session": "full" | "vault_only"`).
  - A password `unlock()` while `VaultOnly` upgrades to `Full` (same code path as today).
- `now` and `boot_time` come from Swift as plain integers: they are not secret, the core has no
  clock and no `unsafe` (sysctl) access, and tests inject them. An attacker who controls the app's
  inputs already controls the unlocked process (T-29 scope).
- `wasm-bindings` exports none of these (web has no biometric unlock).

### 2.3 `apple-ffi` (UniFFI)
`Core.seal_biometric(now_unix: u64, boot_time_unix: u64) -> BiometricSeal { wrap, unlock_key }` (as built: the core draws `BUK`, see §2.2),
`Core.unlock_biometric(buk: Vec<u8>, wrap: Vec<u8>, now_unix: u64, boot_time_unix: u64)`,
`Core.has_password_session() -> bool`. `buk` (unlock) arrives as Swift `Data` that Swift overwrites after the
call (the existing `SecretBytes` pattern); Rust wipes its `Vec` on every path, including length
errors. Nothing returns the VMK; the only key that leaves the core is the one-time `BUK` from `seal_biometric` (R-NAT-2). `CoreError+Code.swift` / `UrkeyError` gain
`passwordRequired`.

### 2.4 Test vectors (crypto §12, R-NAT-3)
- `tests/fixtures/crypto-v1/containers.json`: one `local_biometric_vmk_wrap` case (fixed test key,
  nonce, ids, salt; plaintext with `not_after`/`boot_time`) plus negative cases (wrong `device_id`,
  wrong `kdf_salt`, wrong `vmk_id`/`key_ref`, flipped header byte, truncated), so the "each kind"
  rule of §12 holds.
- New **`tests/fixtures/crypto-v1/biometric-unlock.json`** (TEST-ONLY label): policy cases on a
  validly sealed wrap: `now = not_after` opens; `now = not_after + 1` fails; boot time ±1 fails; a
  correctly sealed 32-byte and 56-byte plaintext fails the length rule; `not_after = seal_time +
  1 209 600`. Generated by `URKEY_WRITE_VECTORS=1 … --test vectors` (a spec change, owner review).
- Consumers: `crates/crypto-core/tests/vectors.rs` (native), `tests/wasm.rs` (its kind match learns
  0x08), `tests/interop/python/verify_crypto_v1.py` (`KINDS` + `key_ref_and_context` gain the kind,
  new `verify_biometric`), and a `UrkeyCoreTests` case that opens the 0x08 vector through
  the Swift binding (R-NAT-3).

## 3. Keychain item, lifecycle and when the password is still needed

### 3.1 The `BUK` item
| Attribute | Value | Why |
|-----------|-------|-----|
| class / service / account | generic password, `dev.urkey.app`, `buk:<account_id>` (`SecretName.biometricUnlockKey`, already reserved in `native-apps.md` §1.1) | same naming as `ask:`/`device-seed:` |
| access control | `SecAccessControlCreateWithFlags(kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet)` | spec §8.4. **Not** `.biometryAny` (an added finger/face must not open it, T-29), no `.devicePasscode`/`.userPresence` fallback (the device passcode must not replace the master password), no `.watch` |
| synchronizable | `false`; `kSecUseDataProtectionKeychain = true` | never in iCloud Keychain; biometric ACLs need the data protection keychain |
| access group | the shared group `$(AppIdentifierPrefix)dev.urkey.shared` (ios-app.md §2) | the AutoFill extension reads it |
| label | "UrKey biometric unlock key" | non-secret |

Writes are delete-then-add (no prompt: adding and deleting an ACL item needs no authentication);
reads pass an `LAContext` with `localizedReason` ("Unlock UrKey") and `localizedFallbackTitle =
"Use Password"` (our field, not the system passcode). A non-prompting existence check uses
`LAContext.interactionNotAllowed = true` (`errSecInteractionNotAllowed` = present). The legacy-keychain
fallback of `KeychainSecretStore` cannot hold biometric ACLs, so builds without a team id (ad-hoc
`scripts/apple.sh app`, CI) report biometric unlock as unavailable instead of storing a weaker item.

### 3.2 Where the wrap lives
`VaultStore` gains `readBiometricWrap() -> Data?`, `writeBiometricWrap(_:)` (atomic),
`deleteBiometricWrap()`; `FileVaultStore` keeps it as `urkey/biometric-unlock.bin` next to
`profile.json` in the App Group container (iOS) / app container (macOS); `deleteAll()` removes it;
`ReadOnlyVaultStore` allows the read only. `Profile` gains `biometricUnlock: Bool` (key
`biometric_unlock`, absent = `false`): the user's setting, which outlives an expired wrap.

### 3.3 Lifecycle
1. **Enable** (Settings, §4): password confirmation → `Full` session → `seal_biometric` (the core draws
   `BUK` and returns it once) → write wrap (temp + rename) → write `BUK` item →
   `profile.biometricUnlock = true` → wipe `BUK`. A crash between the steps leaves a mismatch that
   simply fails and asks for the password.
2. **Every password unlock in the app** while the setting is on re-seals **with a new `BUK`**
   (replaces the item, no prompt) and a new `not_after`. **[spec clarification C-1]**: ADR 0021 says
   "re-seals with a fresh nonce"; re-using the old `BUK` would need a biometric prompt right after the
   password, so a new `BUK` is drawn each time (strictly stronger, same construction).
3. **Key changes made on this device** (password, Secret Key, vault key; all already need the
   password) re-seal right after `commit` stores the new account state (`VaultSession+KeyChanges`).
4. **Biometric unlock**: preconditions checked first (setting on, wrap present, `needsSecretKey` false,
   `pendingAccount == nil`, `account != nil`, not revoked, biometry available) → read `BUK` (prompt)
   → `unlock_biometric(now, bootTime)` → `VaultOnly` session → wipe `BUK`. Sync and session refresh
   then run as after a password unlock (device key, crypto §7.9).
5. **Disable**, **sign-out**, `removeLocalAccount`, **revocation** (`handleRevoked`) and the
   recovery path (it starts from `removeLocalAccount`): delete wrap and `BUK` item.

### 3.4 Failure handling and the uniform-error rule
| Outcome | What happens | User sees |
|---------|--------------|-----------|
| User cancels the prompt / taps "Use Password" | nothing deleted | password field, no error |
| `unlock_biometric` fails (`decrypt`: expired, rebooted, stale salt or vmk_id, tampered) | delete wrap **and the `BUK` item** (app; the AutoFill extension deletes them too, narrowing C-2; proposed in ADR 0024, built as the default unless the owner objects) | "Enter your master password." (one text for every cause) |
| Item unreadable although profile says on (`errSecItemNotFound`/auth failure: enrolment changed or passcode removed) | delete wrap and item, **turn the setting off** (Q-N5-2) | "Touch ID / Face ID changed. Unlock with your password, then turn it on again in Settings." |
| System biometric lockout (`LAError.biometryLockout`), biometry not enrolled/available | nothing deleted | password field; the button is hidden while unavailable |

The message never says which check failed (crypto §10); the "changed" text is driven only by the
Keychain result, not by anything decrypted. No own failure counter: the system locks biometry after
its own limit and our item has no passcode fallback, so lockout means "password" (Q-N5-4).
**[spec clarification C-3]**: "any failure → delete the wrap" applies to failures of the wrap and
its checks, not to a user cancel or a system lockout.

**Proposed in ADR 0024 (built as the default unless the owner objects):** besides the table, the
app keeps a non-secret pre-check copy of `not_after` and `boot_time` in `Profile`. Before showing
the biometric prompt it compares them with the clock and boot time and, when they say the wrap is
dead, deletes wrap and `BUK` and shows the password field without a doomed prompt (L2). The
encrypted copy stays authoritative: tampering with the `Profile` copy can only cause an unneeded
prompt or an early password request, never an accepted wrap (M2/L2).

### 3.5 When the master password is still required
(Expiry and reboot are enforced by the app and the core, and, as proposed in ADR 0024, by deleting
`BUK` and the wrap on any policy failure; the guarantee holds against an attacker limited to the
app's UI, not against code running in the Keychain access group.) Setting off (default); the first unlock after enabling is the enabling password itself; 14 days
after the last password unlock; after every restart; after a password, Secret Key or vault-key change
on another device (stale context) and `needsSecretKey`/`pendingAccount` (vault key changed elsewhere:
the rotation path needs the old envelope opened with the password, `VaultSession.unlockOntoNewVaultKey`);
after an enrolment change or passcode removal; during system biometric lockout; after revocation,
sign-out or recovery (everything deleted); for every step-up operation (password change, Secret Key
rotation, Recovery Key replacement, vault-key rotation, device revocation), export, and showing the
Emergency Kit / Secret Key (`password_required` → the app asks once and upgrades the session to `Full`).

## 4. Settings
- macOS Settings › Security (`SecurityTab` in `apps/apple/Urkey/SettingsView.swift`) and iOS Settings
  (`apps/apple/Urkey/iOS/SettingsList.swift`): a row "Unlock with Touch ID" / "Face ID" (name from
  `LAContext.biometryType`), off by default, with the help text "Anyone whose fingerprint or face is
  enrolled on this device can open UrKey. Your master password is still needed every 14 days, after a
  restart and for security changes."
- Turning on opens a sheet "Confirm with your master password"; a wrong password shows the usual
  unlock error and stores nothing. Turning off needs no password (Q-N5-1) and deletes both at once.
- Unavailable (no biometry, not enrolled, no device passcode): the row is disabled with the reason; nothing is stored.
- A Mac build without a team id (`.notInThisBuild`, decided in `Bootstrap.swift` by the Keychain group in the app): no switch, only one
  sentence that this build opens with the master password. The lock screen, menu bar and SSH unlock dialog show no Touch ID there. Touch ID
  to **approve** an SSH request needs no stored key and works in both kinds. The kind is chosen with `scripts/apple.sh app --touch-id` or
  `--no-touch-id` (`docs/operations/alpha.md`).
- Model: `SettingsModel` (`UrkeyAppModel/SettingsModels.swift`) gains `biometricUnlock` state,
  `enableBiometricUnlock(password:)`, `disableBiometricUnlock()`; a small `PasswordConfirmModel`
  serves every `passwordRequired` case (export, replace Recovery Key, revoke device, show kit).

## 5. UI flows
- **`AppModel` / `LockModel`** (`UrkeyAppModel/AppModel.swift`, `OnboardingModels.swift`): `LockModel`
  gains `biometricOption: BiometricOption?` (`.touchID`, `.faceID`; nil when §3.3 step 4's preconditions
  fail) and `unlockWithBiometrics()`. Auto-prompt **once** each time the lock screen appears for a
  manual/idle/background/sleep/screen-lock/user-switch lock (macOS: when the window is key; iOS: when the
  scene becomes active); never after `keysChanged`, never again after a cancel in the same appearance.
- **macOS lock screen and menu bar panel** (`LockView.swift`, `MenuBarViews.swift`; owner request 2026-12-29, replaces
  the once-per-lock prompt on the Mac): the lock screen stays as it is, but in place of the password field and
  "Unlock" it shows Apple's embedded fingerprint with "Touch ID to unlock"; in the panel the fingerprint is the picture. The sensor waits **whenever the
  window or the panel is the key window**, without a click and without a system window (`BiometricSurface`, as in ADR
  0030). It also waits right after the user pressed Lock: Touch ID needs a deliberate touch, unlike Face ID. It stops
  when the window loses the focus, the panel closes, the Mac's screen locks, the Mac sleeps or the user is switched
  (`MacScreen`), and only one of lock screen, panel and SSH dialog waits at a time (the SSH dialog wins). "Use master
  password" (also Return) shows the password field for the rest of this lock, with the fingerprint button to go back; in
  the panel it opens the main window. After a cancel or an unrecognised finger nothing asks again by itself in the same
  appearance: "Try Touch ID again". Never after `keysChanged`; after a lockout or a refusal the password field with the
  §3.4 text.
  Apple's fingerprint fades while something covers it (its guard against fake overlays; we do not switch it off). macOS
  27.2 also reports a cover about a second after a window stops drawing, so `TouchIDView` keeps one faint point
  behind the fingerprint changing; nothing of ours may be drawn over it.
- **iOS lock screen** (same `LockView`, iOS layout): "Unlock with Face ID" (or Touch ID on iPad);
  `PrivacyCover` unchanged; `NSFaceIDUsageDescription` added to `Config/Urkey-iOS-Info.plist` and
  `Config/UrkeyAutoFill-Info.plist`.
- **AutoFill extension**: `AutoFillUnlockMethod` (`UrkeyAppModel/AutoFillModel.swift`) gains
  `case biometric(BiometricOption)`; `unlockMethods` becomes computed from `AutoFillProviding`
  (new `availableUnlockMethods()` and `unlockWithBiometrics()` on `AutoFillSession`). The sheet shows
  "Unlock with Face ID" first and auto-prompts once (not after the user pressed Lock themselves: the prompt would unlock the vault they just locked, so a manual lock shows the button only); the password field below is unchanged. The
  biometric path does **no Argon2id**, so the memory guard (ios-app.md §6.3) applies to the password
  path only; with biometric unlock the extension needs roughly the core plus UI, which removes the
  main risk behind O-23 for users who enable it (O-23 still measures the password path).
- Extension rules stay (ios-app.md §6.5): it reads the wrap and `BUK`, never writes. **[spec
  clarification C-2, narrowed again by ADR 0024 (proposed, built as the default unless the owner
  objects)]**: the extension never writes or re-seals, but on a wrap or policy failure it may
  **delete** (never write) the `BUK` item and the wrap, so an expired or rebooted wrap does not
  linger for code in the access group. A password unlock inside the extension does not re-seal.
- After the extension finishes, `lock()` drops the `VaultOnly` session as today (R-IOS-3).

## 6. Swift seams and testing (no screen capture, no real biometrics in automated tests)
New UrkeyKit types (folder `Sources/UrkeyKit/Biometrics/`), each with a fake in the test targets:
- `BiometricAuthenticating`: `availability() -> BiometricAvailability` (`.available(.touchID | .faceID)`,
  `.notEnrolled`, `.lockedOut`, `.noPasscode`, `.unavailable`); real `LABiometrics` wraps `LAContext`.
- `BiometricKeyStore`: `store(_ buk: SecretBytes, accountId:)`, `read(accountId:reason:) async throws
  -> SecretBytes` (throws `.cancelled`, `.lockedOut`, `.invalidated`), `exists(accountId:) -> Bool`,
  `delete(accountId:)`; real `KeychainBiometricKeyStore` (§3.1). Separate from `SecretStore`, whose
  `read` is synchronous and never prompts.
- `BootTimeSource`: `bootTimeUnixSeconds() -> UInt64` (`sysctlbyname("kern.boottime")`); wall time comes
  from the existing `UrkeyEnvironment.now`. `UrkeyEnvironment` gains `biometrics`, `biometricKeys`,
  `bootTime` with "unavailable" defaults so existing call sites and tests do not change.
- `BiometricUnlockService` (internal, used by `VaultSession` and `AutoFillSession`): enable, disable,
  reseal, unlock, cleanup; the only place that touches the wrap and `BUK`.

| Layer | Tests (automated) |
|-------|-------------------|
| Rust | crypto-core unit + vectors (native, WASM, Python); client-core: seal needs `Full`; `VaultOnly` can list/reveal/save/sync but every step-up/export/kit call is `password_required`; password upgrade; lock wipes; stale salt/vmk_id/device, expiry boundary, boot mismatch all `decrypt`; `assert_not_debug!`; apple-ffi round trip and refusal of a 31-byte `BUK` (wiped) |
| UrkeyKit (`swift test`, macOS + iOS sim) | `BiometricUnlockTests` with `FakeBiometricKeyStore` (scripted success/cancel/lockout/invalidated), `FakeBootTime`, `ManualClock`/`now`, real core with fast KDF: enable writes item + wrap + flag; reseal draws a new `BUK`; reboot/expiry delete the wrap; cancel deletes nothing; invalidated turns the setting off; sign-out/revoke/remove delete both; key change reseals; `pendingAccount`/`needsSecretKey` refuse; `AutoFillSession` biometric path with a `FileVaultStore` whose files stay byte-for-byte unchanged on success and failure, memory probe not consulted |
| UrkeyAppModel | `LockModel` offers/hides the option, auto-prompts once, cancel shows no error, §3.4 texts; `SettingsModel` enable needs the password, disable does not; `PasswordConfirmModel` upgrade then retries the operation; `AutoFillModel.unlockMethods` |
| App-hosted (`UrkeyTests`, simulator) | extend `KeychainHostedTests`: the `BUK` item has `kSecAttrAccessControl`, accessibility `akpu` (`WhenPasscodeSetThisDeviceOnly`), not synchronizable, the shared access group; a non-interactive read returns `errSecInteractionNotAllowed`. If the simulator refuses `akpu` items without a passcode, the test records it and the row moves to the owner list (as with R-MAC-2) |
| UI tests | existing UI-test mode injects a fake that succeeds or cancels: button visible, unlock succeeds, cancel falls back to the field (accessibility identifiers `lock.biometric`, `settings.biometric`, `autofill.biometric`); no screenshots or recordings |

**Only a real device can prove** (owner rows in `docs/operations/manual-test.md` §7 and §8, needs a
team id, O-18): the Touch ID / Face ID prompt and its texts; that an added finger/face or a removed
passcode makes the item unreadable; that a restart and the 14-day limit ask for the password; system
lockout behaviour; Face ID inside the AutoFill sheet in Safari and one app; extension memory on the
biometric path; and that `kern.boottime` stays equal over days of sleep and NTP adjustments (R-4).

## 7. Work breakdown (one task per session)
| Task | Scope and files | Done when |
|------|-----------------|-----------|
| **N5.1** ✅ ⏸ owner crypto review | crypto spec change-log entries for C-1…C-3 (no format change); `crypto-core` `secret.rs`, `container.rs`, `no_debug.rs`, fuzz target; vectors in `containers.json` + new `biometric-unlock.json`, `tests/fixtures/crypto-v1/README.md`, `tests/vectors.rs`, `tests/wasm.rs`, `verify_crypto_v1.py` | native, WASM and Python vector checks green; `cargo test -p crypto-core --features test-vectors`; listed in PROGRESS as waiting on owner review (CLAUDE.md: crypto changes need vectors and owner review). **Done as:** commit c54c54d, `crypto-core` kind 0x08 with `BiometricUnlockKey`, `wrap_vmk_biometric` / `unwrap_vmk_biometric`, vectors, Python check, fuzz target as designed. |
| **N5.2** ✅ ⏸ owner review (key handling) | `vault-core/src/account.rs` (`seal_biometric`, `open_biometric`), `client-core/src/lib.rs` (`Session`, `password_required`, new methods, `status`) + tests | §6 Rust rows green; `scripts/dev.sh check` green (web unaffected). **Done as:** `vault-core::account` has `seal_biometric`, `open_biometric` (the policy now lives in `crypto-core::BiometricWrapContents::into_vmk_checked`, after review finding M1; it was `check_biometric_policy`) (`now <= not_after`, boot time equal, and the Q-N5-6 rollback rule `now >= not_after - 14 d - 1 h`, one `decrypt` error), tested against `biometric-unlock.json` (policy and layout cases consumed by code, rollback cases derived from its `seal_time`). `client-core` has `enum Session { Full, VaultOnly }`, the code `password_required` (`PASSWORD_REQUIRED`) for `stepup_request`, `prepare_password_change`, `prepare_secret_key_rotation`, `prepare_recovery_key`, `prepare_rekey`, `export_vault`, `secret_key_text`, `prepare_relogin` and `seal_biometric`, `has_password_session()`, `status().session` (`locked` / `full` / `vault_only`), `unlock_biometric(unlock_key, wrap, now, boot)` and `seal_biometric(now, boot) -> BiometricSeal { wrap, unlock_key }`. **Deviation from §2.2:** the core draws the new `BUK` (OS CSPRNG) and returns it from `seal_biometric` for the platform to store, instead of the platform drawing it and passing it in; one fewer secret copy on the Swift side, the unlock path is unchanged. A table test (`every_public_method_is_classified`) fails when a public `Core` method is added without being classified as guarded or not. N5.3 exposes it through `apple-ffi` accordingly. |
| **N5.3** ✅ | `apple-ffi/src/lib.rs` + its tests, `scripts/apple.sh build`, `UrkeyCore` `CoreError+Code.swift`, `UrkeyCoreTests` vector case | R-NAT-2 review note in the PR; `scripts/apple.sh test` green. **Done as:** `Core.has_password_session()`, `Core.seal_biometric(now_unix, boot_time_unix) -> BiometricSeal { wrap, unlock_key }` and `Core.unlock_biometric(unlock_key, wrap, now_unix, boot_time_unix)` (all bytes as `Vec<u8>`, times as `u64` from Swift; `unlock_key` wiped on every Rust path). **Deviation from §2.3 (accepted):** the core draws the new `BUK` (N5.2) and `seal_biometric` returns it once, instead of Swift drawing it and passing it in; it is the only key material that leaves the core (R-NAT-2 review note: one 32-byte key, once per password unlock, to be stored behind biometrics and wiped by `SecretBytes`; the VMK, auth key and every other key still never cross). The `BiometricSeal` record has no `Debug` (in the `assert_not_debug!` guard). The UniFFI record lowering copies the `Vec` into a `RustBuffer` that is freed unzeroed: the same residual as `CreatedAccount.secret_key` today, listed for the owner's review. Swift tests (`UrkeyCoreTests`): a seal, lock, unlock round trip with the uniform `decrypt` refusals (wrong key, 31-byte key, expired, restarted), the `password_required` refusals of a vault-only session, and `biometric-unlock.json` (crypto cases and policy cases) opened through the binding against an account state built to match its context. `UrkeyError.passwordRequired` (plain text "Enter your master password to continue.") maps the new code. |
| **N5.4** ✅ | UrkeyKit `Biometrics/` protocols + real types, `SecretStore.swift` (`biometricUnlockKey`), `VaultStore.swift`/`FileVaultStore.swift`/`ReadOnlyVaultStore.swift` (wrap file), `Profile.swift` (flag, plus the non-secret `not_after`/`boot_time` pre-check copy, ADR 0024), `UrkeyEnvironment.swift`, `CoreActor.swift` wrappers; `KeychainHostedTests` | storage + hosted attribute tests green or the simulator limit recorded; `BUK` is deleted together with the wrap on any wrap/policy failure (ADR 0024). **Done as:** `Biometrics/BiometricTypes.swift` (`BiometricAuthenticating` with `availability()` (`.available(.touchID/.faceID)`, `.notEnrolled`, `.lockedOut`, `.noPasscode`, `.unavailable`) and `evaluate(reason:)`; `BiometricKeyStore`; `BootTimeSource` + `SystemBootTime` (`kern.boottime`, throws when unreadable, which only ever means "ask for the password"); `BiometricError`; `BiometricSealResult`; "unavailable" defaults that `UrkeyEnvironment` now carries as `biometrics`, `biometricKeys`, `bootTime`), `Biometrics/KeychainBiometricKeyStore.swift` (the §3.1 item: `buk:<account_id>`, `WhenPasscodeSetThisDeviceOnly` + `.biometryCurrentSet`, not synchronizable, data protection keychain, access group, no legacy fallback; `read` runs `SecItemCopyMatching` off the caller's executor and is what shows the prompt; `LABiometrics` over `LAContext`), `Biometrics/Fakes.swift` (`FakeBiometric`, `FixedBootTime`, `InMemoryBiometricKeyStore`, public), and `Biometrics/BiometricUnlockStorage.swift`, which holds the storage rules so N5.5's service only orchestrates: `save` (wrap, then key, then profile; any failure cleans up), `precheck`/`begin` (ADR 0024 copy comparison before any prompt; an expired, restarted, rolled-back or lost wrap deletes both and shows no prompt), cancel, lockout and "unavailable" delete nothing, an unreadable key deletes both and turns the setting off (Q-N5-2), `failed` (a core failure: delete both, keep the setting), `disable`. `VaultStore` gained `readBiometricWrap/writeBiometricWrap/deleteBiometricWrap` (`FileVaultStore`: `biometric-unlock.bin`, atomic, 0600, removed by `deleteAll`); `ReadOnlyVaultStore` reads and **deletes** the wrap and refuses to write it (ADR 0024, narrows §3.2). `Profile` gained `biometric_unlock`, `biometric_not_after`, `biometric_boot_time` (optional, version stays 1). `CoreActor` gained `hasPasswordSession`, `sealBiometric(now:bootTime:)` (returns the one-time key as `SecretBytes`) and `unlockBiometric(key:wrap:now:bootTime:)` (every failure is `couldNotUnlock`). Tests: `BiometricStorageTests` (deterministic, fakes) and two hosted tests in `KeychainHostedTests`. **Hosted attribute test:** `KeychainHostedTests` stores the item through `KeychainBiometricKeyStore` and checks the account name `buk:<id>`, `akpu` accessibility, a set access control, not synchronizable, the shared access group, replace and delete, and a non-prompting `exists`. A probe decides whether the host accepts such an item. **Result 2026-11-28: it ran and passed on the iOS simulator (`scripts/apple.sh ios`)**; on the ad-hoc macOS build (no team id, `-34018`) it is skipped with that reason, and a second test there checks that the store reports `unavailable` and stores nothing. Not proven by this test (device-only, owner rows with N5.9): that a read shows the system prompt, that an added finger/face or removed passcode invalidates the item, and the `errSecAuthFailed` lockout-versus-invalidated mapping in `readError` |
| **N5.5** ✅ | `BiometricUnlockService`, `VaultSession.swift` (unlock, cleanup in `removeLocalAccount`/`handleRevoked`, `reauthenticate(password:)`), `VaultSession+KeyChanges.swift` (reseal after commit), `AutoFillSession.swift` (extension may delete, never write, `BUK` and the wrap on a policy failure, ADR 0024; pre-check before the prompt); `BiometricUnlockTests`, `AutoFillSessionTests` | UrkeyKit rows of §6 green on macOS and the iOS simulator **Done as:** `Biometrics/BiometricUnlockService.swift` (internal; enable, `reseal`, disable, `option`, `unlock(into:epoch:)`; the only join of core, `BiometricUnlockStorage` and the seams). `VaultSession+Biometrics.swift`: `enableBiometricUnlock(password:)` (confirms the password by unlocking again, so the session is Full; wrong password stores nothing), `disableBiometricUnlock()` (no password, Q-N5-1), `unlockWithBiometrics() -> BiometricUnlockOutcome` (`unlocked`, `passwordNeeded`, `cancelled`, `lockedOut`, `unavailable`, `biometryChanged`; core failures are not thrown, they are `passwordNeeded`; a lock during the prompt wins via `lockEpoch`, `locked` is thrown), `biometricOption()`, `biometricStatus()`, `hasPasswordSession`, `reauthenticate(password:)` (upgrades VaultOnly to Full and re-seals). Re-seal with a fresh `BUK` after every password unlock and after each key change (`commit`) when the setting is on; if it cannot seal (no usable biometrics) the pair is deleted, and biometrics gone for good turn the setting off. `rotateSecretKey`/`rotateVaultKey` upgrade the session themselves because they receive the password. Sign-out, `removeLocalAccount` (also the start of recovery) and revocation delete `BUK` and the wrap; a revoked device never re-seals (also not on export). `VaultSession` re-reads the biometric `Profile` fields after every storage operation so its own `writeProfile` never restores old values. `AutoFillSession`: `biometricOption()` (pre-check, may delete a dead wrap, no prompt), `unlockWithBiometrics()`, no Argon2id and no memory probe on this path (`check()` no longer returns `lowMemory` while a biometric option is on offer; a password unlock still checks it), only deletion through `ReadOnlyVaultStore`, lock-generation pattern kept. `InMemoryVaultStore` gained `mutations` and `wrapDeletions` counters. Tests: `BiometricUnlockTests` (36, real core with fast KDF, fakes for prompt, key, boot time, clock). **Not covered here:** `rotateVaultKey` re-seal (the fake Worker has no rekey endpoint; it shares `commit` with the tested changes; add to the e2e suite), and a push in a VaultOnly session (fake Worker has no push; sync pulls are tested). |
| **N5.6** ✅ | `AppModel.swift`, `OnboardingModels.swift` (`LockModel`), `SettingsModels.swift`, `AutoFillModel.swift`, `PasswordConfirmModel`; `ModelTests`, `AutoFillModelTests` | UrkeyAppModel rows green **Done as:** `BiometricModels.swift` (`BiometricNotice` with the uniform texts, `BiometricKind.displayName`, `PasswordConfirmModel` that empties its field before awaiting, `PromptResult`). `AppModel`: `isVaultOnly`, `unlockWithBiometrics()`, `biometricOption()`, `reauthenticate(password:)`, `refreshSessionKind()`, one auto-prompt budget per lock (spent when used, not granted after `keysChanged`). `LockModel`: `biometricOption`, `biometricNotice`, `appeared()` (refresh, then prompt once per lock, never after a cancel, `keysChanged` or a needed Secret Key), `unlockWithBiometrics()` (cancel: no error, button stays; other failures hide the button with a notice). `SettingsModel`: `biometricStatus`, `beginEnableBiometricUnlock()` (returns the password sheet), `disableBiometricUnlock()`, `passwordPrompt`/`promptResult`; export and a new Recovery Key that hit `passwordRequired` open the prompt, upgrade the session and retry; `DevicesModel.revoke` does the same. `AutoFillModel`: `unlockMethods` `[.biometric(kind), .password]`, `promptBiometricsOnce()`, `unlockWithBiometrics()` with the same fallbacks. Deviation: `AutoFillUnlockMethod.biometric` carries a `BiometricKind` (there is no `BiometricOption` type). Showing the Secret Key / Emergency Kit has no Swift API yet, so no prompt flow exists for it. Tests: `BiometricModelTests` (19) and 7 new `AutoFillModelTests`. |
| **N5.7** | macOS: `LockView.swift`, `SettingsView.swift`, password-confirm sheet, `Bootstrap.swift` (real stores only with a team id), UI-test fake wiring; `CreateLockUnlockUITests` case | `scripts/apple.sh app` and `uitest` green **Done as:** `Bootstrap.swift` wires `LABiometrics`, `KeychainBiometricKeyStore(accessGroup:)` and `SystemBootTime` into `UrkeyEnvironment`; on the Mac only when the build has a keychain group (a team id), otherwise the "unavailable" defaults stay (Q-N5-9, no legacy fallback); iOS always uses the real ones. DEBUG test mode with `-UrkeyFakeBiometric YES` (compiled out of release builds, ignored without `-UrkeyTestMode`) swaps in `FakeBiometric` (Touch ID on the Mac, Face ID on iOS) and `InMemoryBiometricKeyStore`. `LockView`: "Unlock with Touch ID / Face ID" button (`lock.biometric`) above the password field, the `BiometricNotice` text under it (`lock.biometric.notice`), and `LockModel.appeared()` run by `.task(id: scenePhase)` only while the scene is active (once per lock, the model spends the budget). `SettingsView` (`SecurityTab`, shared by the Mac tab and the iOS page): an "Unlock" section with the toggle (`settings.biometric`; turning it on opens the `ConfirmPasswordSheet` for `PasswordConfirmModel`, off is immediate), the help text, the reason when unavailable (`settings.biometric.status`: not enrolled, locked out, no passcode, not in this build) and a banner while the session is biometric (`settings.biometric.vaultOnly`). The same sheet (`confirm.password`, `confirm.submit`, `confirm.error`, `confirm.cancel`) serves guarded operations: export (the Mac save panel opens after the retried export arrives as `promptResult`), Replace Recovery Key (its own password dialog now upgrades a biometric session first: `SettingsModel.replaceRecoveryKey(password:)`) and device removal (`DevicesTab`). Change password, Secret Key and vault key already take the password in their dialogs. `NSFaceIDUsageDescription` is not needed on macOS (Touch ID has no usage key). New `BiometricUITests` (Mac UI test 5): create account, wrong then right password to enable, lock, unlock with the fake biometric, Settings says the session is biometric, Replace Recovery Key refuses a wrong password and shows the new key after the right one. Existing 4 UI tests untouched. **Mac UI tests not run yet (2026-11-28):** `scripts/apple.sh uitest --debug` builds (the new test and the app-hosted tests compile) but the test host stops at the XCTest start-up handshake (`_prepareTestConfigurationAndIDESession`, no UI test runner is ever launched), twice, once with `CGSSessionScreenIsLocked = true`; the 5 Mac UI tests, including `BiometricUITests`, have to be run on an unlocked, awake Mac. **Not done:** showing the Secret Key / Emergency Kit in a biometric session (no Swift API yet, see N5.6). |
| **N5.8** | iOS + extension: `LockView` iOS layout, `iOS/SettingsList.swift`, `IOSLockWiring.swift` (prompt on activation), `UrkeyAutoFill/AutoFillView.swift` (skip the prompt on a failed pre-check, ADR 0024), `ExtensionBootstrap.swift`, both Info.plists; `IOSUITests` case | `scripts/apple.sh test` + iOS UI tests green; appex still embeds with expected keys **Done as:** the iOS app shares `LockView` and `SecurityTab` (Face ID wording from the availability kind; `SettingsList` needed no change because its Security row pushes `SecurityTab`; the prompt on activation is the `scenePhase` task in `LockView`, so `IOSLockWiring` is unchanged). `NSFaceIDUsageDescription` in `Config/Urkey-iOS-Info.plist` and `Config/UrkeyAutoFill-Info.plist` (plain text, no secret). `UrkeyAutoFill/AutoFillView.swift`: "Unlock with Face ID / Touch ID" (`autofill.biometric`) above the password field, the notice (`autofill.biometric.notice`), one auto-prompt per request (`promptBiometricsOnce()` after `start()`, which already runs the pre-check, so a dead wrap shows no prompt), the password field focused only when no biometric is on offer (the keyboard would cover the prompt). `ExtensionBootstrap` passes `LABiometrics`, `KeychainBiometricKeyStore(accessGroup:)` and `SystemBootTime` to `AutoFillSession`, which wraps the store read-only (reads, deletes, never writes) and opens no network client. New `IOSUITests.testEnableBiometricThenLockAndUnlockWithIt` (iOS UI test 4): enable with a wrong then the right password, lock, unlock with the fake Face ID, Settings says the session is biometric. No hosted-test change was needed. **Real-device only (owner, N5.9 rows):** the Face ID / Touch ID system prompt and its text (`NSFaceIDUsageDescription` shown once on iOS); that the extension sheet can show the prompt inside Safari and another app and that the auto-prompt does not race the sheet presentation; that adding a face or finger, or removing the passcode, makes the Keychain item unreadable (the `errSecAuthFailed` mapping); system lockout; `kern.boottime` stability; extension memory on the biometric path; the Mac Touch ID prompt in a team-signed build (an ad-hoc build reports the row as unavailable). The UI tests drive a fake, so they prove the screens and the flow, not the sensor. **E2E (real Worker, `UrkeyE2ETests`):** `biometricUnlockEditSyncPasswordChangeAndVaultKeyRotationAgainstTheRealWorker` covers enable, lock, biometric unlock into a vault-only session, edit and push, a second device sees it, `password_required` for export and Recovery Key, a wrong then right password upgrade, password change and vault-key rotation (the wrap is sealed again each time and the biometric still opens), a password change on another device (the wrap is stale: `passwordNeeded`, wrap and key deleted, password works), disable and sign-out. |
| **N5.9** | wrap-up: `native-apps.md`, `ios-app.md` §6.3 (memory note), threat model T-29 note, `data-model.md` (wrap file, profile flag), manual checklist rows, `PROGRESS.md` (R-MAC-3, R-IOS-5 evidence, O-23 update, owner items) | `scripts/dev.sh check` and `scripts/apple.sh test` green; owner rows listed |

N5.1 and N5.2 can be built and committed before review, but N5.3 onward builds on their API; the
owner's review of N5.1/N5.2 is a gate for M2, not for continuing N5 with test data.

## 8. Questions for the owner (proposed default in bold; I proceed with it unless you object)
- **Q-N5-1** Turning biometric unlock **off**: **no password needed** (it only removes access).
- **Q-N5-2** Enrolment changed / passcode removed: **turn the setting off and say so**; the user turns
  it on again with the password. Alternative: keep it on and re-seal at the next password unlock.
- **Q-N5-3** C-1: **a new `BUK` at every password unlock** instead of re-sealing under the old one.
- **Q-N5-4** Failure counter: **none of our own**; rely on the system's biometric lockout (the item has
  no passcode fallback).
- **Q-N5-5** C-2: the AutoFill extension never re-seals or writes; **ADR 0024 (proposed) lets it delete** `BUK` and the wrap on a policy failure.
- **Q-N5-6** Clock rolled back: **also reject `now < not_after − 14 d − 1 h`** (seal time is derivable,
  no format change; a policy addition to §8.4). Alternative: rely on the boot-time binding only.
- **Q-N5-7** Emergency Kit / Secret Key display in a biometric session: **needs the password**, like
  step-up (the ASK is not loaded into a `VaultOnly` core).
- **Q-N5-8** Auto-prompt: **once per lock-screen appearance**, not after `keysChanged` or a cancel. *Mac, changed by the
  owner 2026-12-29: the sensor waits while the lock screen or the menu bar panel is in front (§5).*
- **Q-N5-9** Biometric unlock without a team id (ad-hoc builds): **unavailable**; no legacy-keychain
  fallback for `BUK`.

## 9. Risks
| # | Risk | Mitigation |
|---|------|-----------|
| R-1 | T-29: someone with an enrolled biometric opens the vault | opt-in, `.biometryCurrentSet`, 14 days, restart, no step-up/export (accepted with ADR 0021) |
| R-2 | Simulator/CI cannot exercise a real prompt or enrolment change | protocol seams + fakes; hosted attribute test; device rows for the owner (§6) |
| R-3 | A `VaultOnly` session reaches a step-up path that forgets to check | the core refuses (`password_required`) regardless of the Swift side; tests per method |
| R-4 | `kern.boottime` shifts when the wall clock is corrected, causing spurious "password needed" | fails safe (asks for the password); owner measures on devices; if it is common, a spec change (tolerance or a boot-session id) goes to the owner |
| R-5 | Swift copies of `BUK` (`Data` from `SecItemCopyMatching`) | wiped right after the FFI call (`SecretBytes`), as for `ask:` today |
| R-6 | Extension reads a wrap the app is replacing | atomic rename; a mismatch fails and asks for the password |
| R-7 | macOS clamshell or a keyboard without Touch ID | availability check hides the button; password always works |

### Update 2026-11-28: explicit biometric step before the Keychain read

`KeychainBiometricKeyStore.read` now calls `LAContext.evaluatePolicy` first and passes the same authenticated context to the
Keychain query (one prompt on a device). The Keychain access rule is still what releases the key; the explicit step also makes a
refused face stop in the iOS Simulator, whose Keychain does not enforce the rule. A refused face, cancel or "Use Password" is
`cancelled` (stay locked, delete nothing), never `invalidated`. Owner review item O-24 covers this change.
