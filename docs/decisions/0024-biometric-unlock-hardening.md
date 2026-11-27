# 0024. Biometric unlock hardening

- Status: **Proposed** (owner to accept). Supersedes nothing; amends the consequences of ADR 0021
  and narrows the spec clarification C-2 in `docs/architecture/biometric-unlock.md`.
- Date: 2026-11-28
- Requirements: R-MAC-3, R-IOS-5. Related: ADR 0021, threat model T-11, T-29, crypto §8.4.
- Origin: findings M2, L2 and L1 of the independent crypto review of N5.1.

## Context
- **M2.** The 14-day and restart rules of the biometric wrap are enforced by the app, not by the
  cryptography: the wrap and the `BUK` Keychain item stay readable after expiry or a reboot. Anyone
  who can run code in the app's Keychain access group, with the device passcode available for the
  `BUK` prompt, can read a leftover `BUK` plus wrap file and obtain the VMK without the master
  password. ADR 0021's statement that T-11 is unchanged after a reboot therefore holds only against
  an attacker limited to the app's UI.
- **L2.** `not_after` and `boot_time` are inside the ciphertext, so the app cannot know a wrap is
  expired before opening it, which needs the biometric prompt. An expired wrap shows a prompt that
  cannot succeed.
- **L1.** The boot time used for the reboot rule is an exact Unix-seconds value derived on Darwin
  from the current clock and an uptime; clock steps (NTP, manual change) shift it, so the exactness
  check can fail without a reboot (safe, but a spurious password request) or, in principle, be
  gamed by a clock change. `kern.bootsessionuuid` is a clock-independent alternative.

## Decision (proposed defaults; built in N5.4-N5.8 unless the owner objects)
1. **Delete on any failure.** On any wrap or policy failure (decrypt error, expiry, reboot,
   rollback, stale context) the app deletes the `BUK` Keychain item **and** the wrap file, not only
   the wrap. The password unlock then seals a new pair (C-1).
2. **The AutoFill extension may delete, never write.** On a wrap or policy failure the extension
   deletes the `BUK` item and the wrap file; it still never creates, replaces or re-seals either.
   This narrows C-2 (which said the extension never deletes).
3. **Non-secret pre-check copy in `Profile`.** The app stores `not_after` and `boot_time` as plain
   fields next to the biometric flag in `Profile`. Before the biometric prompt it compares them with
   the clock and boot time; if they say the wrap is dead, it performs step 1 (or 2) and shows the
   password field without a prompt (L2). The encrypted copy inside the wrap stays authoritative:
   editing the `Profile` copy can only cause an unneeded prompt or an early password request, never
   an accepted wrap, because `into_vmk_checked` (crypto-core) always re-checks the sealed values.
4. **State the scope.** Threat model T-29 and T-11 say that the 14-day and restart rules hold
   against an attacker limited to the app's UI, not against code running in the Keychain access
   group (done in the threat-model note).
5. **L1 stays as specified.** No format change now. Recorded as a follow-up: if the owner wants a
   clock-independent reboot rule, replace `boot_time` by `kern.bootsessionuuid` (a format change to
   the 0x08 plaintext, new vectors) and make the clock-rollback bound mandatory, since the UUID has
   no ordering.

## Alternatives considered
- **Keep ADR 0021 as is** (stale `BUK` stays until the next password unlock): smaller, but leaves a
  key and wrap on disk for as long as the app is not opened.
- **Make the extension never delete** (C-2 as written): keeps the extension read-only, but an
  expired wrap lingers whenever only the extension is used.
- **A Keychain item that the system expires or invalidates at reboot** (no API for a boot-bound
  item with biometry on iOS and macOS): not available.
- **`kern.bootsessionuuid` now**: more robust, but a spec/format change for an edge case; deferred.
- **Move `not_after` outside the ciphertext, bound in the AAD**: lets the app check without a
  prompt but changes the format; the Profile copy gives the same result with no format change.

## Consequences
- The leftover window narrows to the time between the expiry or reboot and the next time any of the
  app or the extension runs; it does not close, since code in the access group can still act first.
  The guarantee remains "UI-only attacker", now stated.
- `Profile` gains two non-secret fields; the extension gains delete rights on two items, so its
  access-group permissions need a test (it may delete, a write attempt must fail the design rule).
- Failure paths in N5.4 (Profile fields, `BUK` deletion), N5.5 (service and `AutoFillSession`) and
  N5.8 (extension) get extra tests: failure deletes both items; a pre-check failure shows no prompt;
  a tampered `Profile` copy never unlocks.
- No change to the crypto spec format, vectors or ADR 0021's text. If accepted, the change logs of
  `biometric-unlock.md` and crypto §8.4 (C-2) note the narrowing.
