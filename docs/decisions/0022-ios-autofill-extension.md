# 0022. iOS Password AutoFill extension

- Status: **Accepted** (owner approved 2026-11-27, O-16)
- Date: 2026-11-27
- Requirements: R-IOS-2, R-IOS-3, R-IOS-4

## Context
B1 in `docs/requirements/v1.1.md` brings iOS AutoFill into scope. iOS runs a credential
provider as an app extension (`ASCredentialProviderViewController`) in its own process with a
tight memory limit, started by the system when the user taps a password field.

## Decision
- **Target**: an AutoFill credential provider extension in the iOS app (ADR 0020), sharing the
  App Group container (encrypted cache, read-only from the extension) and the Keychain access
  group (`ASK`, device seed, `BUK`).
- **Flow**: the system passes the service identifiers (domain or app id). The extension unlocks
  (biometric per ADR 0021, else the password), lists matching logins, and returns an
  `ASPasswordCredential` for the one the user picks. It then calls `Core::lock` and exits; no
  unlocked state outlives the sheet.
- **Matching**: registrable domain (eTLD+1) of the item URL vs the requested domain, using the
  public suffix list compiled into the Rust core (in `vault-core`, so web and native share it);
  exact host matches rank first. App ids are matched only through the app's associated domains
  as given by the system. No fuzzy matching on titles.
- **Quick fill without the sheet** (`ASCredentialIdentityStore`): off by default. When on, the
  app writes identities containing only service domain, username and the item id (no password,
  no TOTP secret, no title) — this data is then stored by iOS outside our encryption, which the
  setting's text says. Turning it off clears the store.
- **One-time codes**: where the OS supports one-time-code credentials, the extension offers the
  item's current TOTP code.
- **Memory**: unlocking runs Argon2id at 64 MiB inside the extension. Measured on a device before
  release (owner, like O-4); if the extension limit is hit, the extension uses biometric unlock
  only and sends the user to the app for password unlock.
- **Sync**: the extension does not sync or write. It reads the cache the app last synced, so a
  credential added on another device appears after the app has synced once.

## Alternatives considered
- Writing passwords into the identity store for one-tap fill: would store secrets outside our
  encryption; rejected.
- Letting the extension sync: more network and failure handling in a short-lived process, and
  two writers to the cache; rejected for V1.1.

## Consequences
- Entitlements (AutoFill, App Groups, Keychain sharing) need the owner's team id before the
  extension can run on a device (R-REL-2).
- The public suffix list becomes a pinned, dated data file in `vault-core`, updated by hand.
