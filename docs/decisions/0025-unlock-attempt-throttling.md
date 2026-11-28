# 0025. Unlock attempt throttling

- Status: **Proposed** (owner to accept). Supersedes nothing; adds a narrow exception to ADR 0022 (the
  AutoFill extension writes one counter file).
- Date: 2026-11-28
- Requirements: R-ACC (unlock), R-IOS-2/3. Related: threat model T-11, T-31, ADR 0021/0022/0024,
  native-apps.md §4.3, ios-app.md §6.

## Context
The vault ciphertext is on disk (and on the server), so a local attacker can brute-force the master
password **offline**; Argon2id and the Secret Key are the real defence (crypto §4, T-11). A throttle
in the app does not slow that attack. What it does slow is guessing **through the app and the
AutoFill extension**: someone who found the phone unlocked with UrKey, or a shoulder-surfer with the
device, typing passwords into the lock screen.

Constraints (owner): it must not wipe data, and it must not let an attacker lock the owner out
permanently.

## Decision
A master-password attempt counter with escalating waits, in `UrkeyKit` (`UnlockThrottle`).

- **Scope.** Every master-password check: the lock screen, `reauthenticate` (step-up, enabling
  biometric unlock), key-change flows that verify the current password, `exportUnsyncedChanges`, and
  the AutoFill extension's password path. **Not** biometric unlock, **not** sign-in / account creation /
  recovery (the server rate-limits those; the password there is not checked against a local vault).
- **Biometric unlock stays available during a wait.** It needs the device owner's biometrics, which
  the system already locks out after repeated failures. A successful biometric unlock does **not**
  reset the counter; only a successful **password** unlock does.
- **Policy.** The first 5 consecutive wrong passwords are free. After the 5th the next attempt must
  wait 30 s; after the 6th 1 min, 7th 2 min, 8th 5 min, 9th 15 min, and 15 min after every further
  one (cap). A wrong password and a refused-by-throttle attempt look the same on screen except for the
  countdown; messages never say which input was wrong.
- **Counting.** An attempt is counted **before** the key derivation starts and cleared on success, so
  killing the app or extension mid-derivation gives no free guess. A throttled attempt is refused
  **before Argon2id runs** (no CPU or memory cost). Failures that say nothing about the password
  (locked, network, secret key missing) are refunded.
- **UI.** A live countdown "Too many attempts. Try again in 2:30." (id `lock.throttle.message`), the
  password field and the Unlock button disabled while it runs, VoiceOver announcements at the start,
  every minute, at 30 and 10 s and at the end. "Forgot your password? Use your Recovery Key" and
  sign-out stay available; waiting is the only way to try another password.
- **Persistence.** `unlock-throttle.json` (format `urkey-throttle`, version 1, mode 0600) in the vault
  container directory: the App Group container on iOS (shared by the app and the AutoFill extension),
  Application Support on macOS. Content: attempt count, wait, wall-clock end, uptime at start, boot
  id. Nothing secret.
- **Extension exception.** The extension's vault store stays read-only. It writes **only** this
  counter file, through its own `ThrottleStore`, never vault data.
- **Clock.** Same boot (`kern.bootsessionuuid`): the remaining wait is computed from a monotonic clock
  (`CLOCK_MONOTONIC_RAW`, counts sleep), so changing the wall clock in either direction does not change
  it. After a restart: the wall clock, but never more than the wait itself, so a clock set far back
  cannot produce a long or permanent lock (rolling it back after a restart can still lengthen it up
  to the wait, rolling it forward after a restart can shorten it).
- **Damage.** A damaged, unreadable or unknown-version file fails closed to the **first wait**,
  counted from now (so it ends), and is replaced; if the file cannot be written the throttle runs from
  memory.

## Alternatives
- **Wipe the vault after N failures:** rejected; an attacker (or a child) could destroy the owner's
  local data, and the server still holds it, so the wipe only adds a denial of service.
- **Lock forever after N failures:** rejected; a permanent lock is a denial of service the attacker
  chooses.
- **Server-side counting only:** insufficient; unlock works offline and uses no server.
- **A longer Argon2id cost:** orthogonal; already the cryptographic defence (D-10).

## Consequences
- A guesser at the UI gets about 9 guesses in the first hour and then 4 per hour, instead of one per
  derivation time.
- The owner who mistypes 5 times waits 30 s once; a correct password clears it.
- **Limits, stated honestly:** the counter is a file. Anyone who can write the container (malware as
  the user, a jailbroken or rooted device, a backup restore) can delete it; it is a UI-level defence.
  Two processes (app and extension) racing on the file can lose one count. Argon2id and the Secret
  Key remain the cryptographic defence against offline attacks.
- Web app and CLI are not covered by this ADR (follow-ups).
