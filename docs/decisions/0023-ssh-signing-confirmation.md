# 0023. Per-use SSH signing confirmation in the macOS app

- Status: **Accepted** (owner approved 2026-11-27, O-16). Amended by ADR 0028 (pre-approved applications, proposed)
  and ADR 0030 (unlock on request, Touch ID inside the prompt).
- Date: 2026-11-27
- Requirements: R-SSH-5, R-SSH-7. Related: ADR 0007, ADR 0016, threat model T-13, T-19.

## Context
V1's agent (`crates/ssh-agent`, run by `urk agent` under launchd) signs for any process of the
same user while the vault is unlocked. A forwarded agent or local malware can therefore use the
keys silently (T-13, T-19). R-SSH-5 asks for a confirmation per use, which needs a UI.

## Decision
- **The macOS app hosts the agent.** It runs the existing `ssh-agent` crate's server (through
  `apple-ffi`, ADR 0019) on its own socket,
  `~/Library/Group Containers/<group>/agent.sock` (0700 directory, 0600 socket, peer-uid check
  as today). The app shows the `SSH_AUTH_SOCK` line to add to `~/.ssh/config`
  (`IdentityAgent`). The CLI agent stays available for headless use and keeps V1 behaviour.
- **Confirmation hook**: `ssh-agent` gains a `Confirm` trait called before each signature with
  the key fingerprint, key title and the peer process (pid from `LOCAL_PEERPID`, executable
  path from `proc_pidpath`). The CLI passes an always-allow implementation (V1 behaviour); the
  app passes one that asks the UI and waits.
- **Prompt**: a small panel: key title, fingerprint, requesting program, and, when the request
  carries a session-bind extension, the destination host. Buttons: Deny (default on Esc),
  Allow, and "Allow for 5 minutes" (scoped to key + executable path). Touch ID can be required
  per key ("Ask for Touch ID") using `LAContext` policy `.deviceOwnerAuthenticationWithBiometrics`
  — a presence check, not a key-hierarchy change.
- **Timeouts**: no answer in 30 s = deny. Locking the vault denies pending requests and clears
  every "allow for" grant.
- **Per-key setting**: "Confirm each use" is on by default for keys imported into the app;
  users can turn it off per key.

## Alternatives considered
- Keep the CLI agent and have it ask the app over XPC: two processes must both be running and
  agree on lock state; more moving parts for the same result.
- `ssh-askpass`-style prompt from the CLI agent: works without the app but cannot show a
  trustworthy native prompt or use Touch ID cleanly; could still be added later for the CLI.

## Consequences
- `crates/ssh-agent` gets a small API addition (the `Confirm` trait), tested with a fake that
  denies; the real-sshd e2e keeps using always-allow.
- The process name shown is a hint, not a security boundary: a process of the same user can
  impersonate another's name. The prompt says "requested by", not "verified".
- R-SSH-5 moves from ⬜ to in progress once this ADR is accepted.
