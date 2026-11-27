# 0021. Apple key storage and biometric unlock

- Status: Proposed (2026-11-27, awaiting owner). **Crypto spec change**: adds container kind
  0x08 and crypto §8.4. Needs owner approval of the spec amendment before any code.
- Date: 2026-11-27
- Requirements: R-MAC-2, R-MAC-3, R-IOS-3, R-IOS-5. Related: ADR 0006 (D-5), threat model T-11.

## Context
Today every unlock derives `KEK_unlock` from the master password and the Secret Key (crypto
§4.1, §7.3). On a phone and in the AutoFill sheet that means typing a long password many times a
day. Apple devices offer biometric gating of Keychain items, enforced by the Secure Enclave. We
want an opt-in "unlock with Touch ID / Face ID" that does not weaken a device whose biometrics
are not available to the attacker, and that does not change anything on the server.

## Decision

### Storage that does not change (ADR 0006 applies to the apps)
- `ASK` and the Ed25519 device seed are Keychain generic-password items, accessibility
  `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, in the app's Keychain access group so the
  AutoFill extension can read them. (The Secure Enclave cannot hold Ed25519 keys, so the device
  key stays a Keychain item, as in the CLI.)

### Biometric unlock (new, opt-in, off by default)
When the user turns it on, the vault must be unlocked with the password at that moment:
1. `BUK ← RAND(32)` (biometric unlock key).
2. Store `BUK` as a Keychain generic-password item with a `SecAccessControl` of
   `kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly` + `.biometryCurrentSet`. The system shows the
   biometric prompt on every read; the item is deleted by the system if the device passcode is
   removed and becomes unreadable if enrolled fingers/faces change.
3. Seal a **local biometric VMK wrap**, container kind **0x08**, alg 0x01 (XChaCha20-Poly1305),
   `key_ref = vmk_id`, encrypting key `BUK`:
   ```text
   context(0x08) = account_id ‖ LP(device_id) ‖ kdf_salt
   plaintext     = VMK (32) ‖ u64be(not_after_unix_seconds) ‖ u64be(boot_time_unix_seconds)
   ```
   Stored only in the local encrypted cache. It is never uploaded or synced.
4. **Biometric unlock**: read `BUK` (system prompt) → open 0x08 with the reader-built context
   (current `account_id`, own `device_id`, current cached `kdf_salt`) and check `key_ref` is the
   current `vmk_id` → check `now ≤ not_after` and that `boot_time` equals the current boot time →
   unlocked session holding `VMK`. Any failure: delete the 0x08 blob, wipe `BUK` from memory,
   ask for the password. One uniform error, as §10 requires.

### Rules
- `not_after` = time of the password unlock + **14 days**: the password is needed at least every
  two weeks, so it is not forgotten. Each password unlock re-seals with a fresh nonce and a new
  `not_after`.
- `boot_time` binding: after a restart the password is needed once.
- A biometric session has the `VMK` but **not** `auth_sk` (which needs `P`). Sync and session
  refresh use the device key and keep working; every step-up operation (crypto §7.8: password
  change, key rotation, device revocation, VMK rotation, export) asks for the password.
- The wrap goes stale by construction when the password or Secret Key changes (`kdf_salt` is in
  the context) or the VMK rotates (`key_ref`); the client then deletes it and asks for the
  password. Revocation, sign-out and "turn off biometric unlock" delete both `BUK` and the blob.
- `BUK` and `VMK` are `Zeroizing` in Rust; the Swift side passes `BUK` to Rust as `Data` that it
  overwrites after the call. `BUK` never leaves Rust in the other direction.
- The crypto work (seal/open of 0x08) is in `crypto-core`/`vault-core` with test vectors;
  Swift only stores and retrieves `BUK` bytes.

## Alternatives considered
- **Secure Enclave P-256 key + ECIES** (`SecKeyCreateEncryptedData`): the wrapping key never
  leaves the SEP. Stronger against an attacker who controls the unlocked device, but adds a
  second, Apple-only AEAD construction to review and test, and gains little here: the gated
  Keychain item is also released only after the SEP checks biometrics. Can be adopted later
  with a new `alg` id.
- **Store the master password in the Keychain** behind biometrics: puts the most sensitive
  secret on disk and keeps it valid across devices if leaked; rejected.
- **Store `U` or `KEK_unlock`**: would also give `auth_sk`, i.e. step-up rights from a
  fingerprint; rejected.

## Consequences
- Threat model: new **T-29**, "attacker with the unlocked-device biometric (enrolled finger,
  coercion) opens the vault without the password". Accepted for users who opt in; limited by
  the 14-day / reboot rules and by step-up still needing the password. T-11 is unchanged for
  devices without biometric unlock and for biometric devices after a reboot.
- Crypto spec: §6.1 table gains kind 0x08, §5.2 gains its context, new §8.4 "Apple devices",
  change-log entry; new vectors in `tests/fixtures/crypto-v1/` (and the Python check).
- Web and CLI are unaffected; they reject kind 0x08 like any kind they do not use.
