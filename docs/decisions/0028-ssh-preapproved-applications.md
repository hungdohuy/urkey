# 0028. Pre-approved applications for the SSH agent

- Status: **Proposed** (built at the owner's request of 2026-12-25; the defaults below are the owner's to
  accept or change, O-29). Amends ADR 0023, which stays in force for everything else. ADR 0030 (accepted) changes one detail: while
  locked the agent has no keys, but its socket stays.
- Date: 2026-12-25
- Requirements: R-SSH-8 (new), R-SSH-5, R-SSH-7. Related: threat model T-13, T-19, T-32.

## Context
The macOS app asks before every SSH signature (ADR 0023). The only relief is "Allow for 5 minutes" or
switching a key's confirmation off for everyone. The owner wants a list of applications that may use
the agent without being asked each time.

The process on the socket is nearly always `/usr/bin/ssh` (or `ssh-keygen` for signed commits), so
approving *that* would approve every process of the user. The useful identity is the application the
request was started from: Terminal in `Terminal → zsh → git → ssh`.

## Decision
- **Who is asking.** UrKey follows the parent chain of the connecting process to the last process before
  `launchd` and checks the **code signature of that running process** (Security.framework). The identity is
  the signing identifier plus the signer: Apple, an Apple team id, or, for ad-hoc signed programs, the exact
  build (code directory hash). Names and paths are for display and never compared.
- **What an approval covers.** One application, for chosen keys or all keys (including later ones), on this
  Mac. "Always allow from Terminal" in the prompt approves that one key; "Add application…" in Settings ›
  SSH starts with all keys and can be narrowed. Nothing is approved by default.
- **When it does not apply** (the prompt still appears):
  - the connection is **forwarded** from another machine. The flag comes from the local `ssh`'s first
    `session-bind`; it is now sticky, because later binds on a forwarded connection come from the remote
    side and could otherwise clear it. An `ssh` that announces nothing is treated the same way;
  - the key has **"Also require Touch ID"** on;
  - the signature cannot be checked, or the application is one of Apple's command line tools (`zsh`, `python3`):
    approving an interpreter would approve anything that runs through it.
- **Lifetime.** Approvals are stored in `ssh-agent.json` (format version 2, mode 0600, per device, not synced)
  and survive a lock and a restart, unlike the 5-minute grants. They matter only while the vault is
  unlocked: locked, the agent has no keys and no socket. Removing the application applies to the next
  request. Signing out or removing the account deletes the file. A damaged or newer file approves nothing.
- The CLI agent (`urk agent`) is unchanged: it never asks (V1 behaviour).

## Alternatives considered
- **Approve the connecting program** (`/usr/bin/ssh`): the same as turning confirmation off.
- **Compare paths or bundle ids:** any process of the user can copy a name or place a file.
- **Any ancestor instead of the top one:** a program could be started below an approved one more easily than
  become its own approved application; the top one also matches how macOS attributes requests.
- **Private API for the "responsible process":** not allowed in a distributed app.
- **A system-wide read entitlement** so that programs outside the Applications folders can be checked: widens
  the sandbox of a password manager. Left to the owner (see below).

## Consequences
- **Weaker than asking each time, by choice.** Everything run inside an approved application can sign
  silently: a malicious script in an approved Terminal, a plug-in in an approved editor, a container behind
  an approved Docker-like app. A process of the same user can also drive an approved application
  (AppleScript, `open`). The Settings text says "and anything you run inside them" (T-32).
- **The sandbox limits what can be checked.** UrKey can read signatures in `/Applications` and the system
  folders, not in the home folder or `/opt/homebrew`. **iTerm with session restoration on** runs its shells
  under a helper in `~/Library`, so it keeps asking (turn restoration off in iTerm to approve it); a `tmux`
  server from Homebrew too. Failure always means "ask".
- An application that replaced itself on disk while running may fail its check until it is restarted.
- An ad-hoc signed program must be approved again after each update.
