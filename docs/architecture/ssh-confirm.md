# N3 design: per-use SSH signing confirmation (R-SSH-5, R-SSH-7, ADR 0023)

Status: **approved by the owner on 2026-11-28 with the defaults of §8** (N3.1 built the same day).
The decision itself is accepted (ADR 0023); this document says how, and lists the choices that
go beyond the ADR (§8).

## 1. Goal and scope

The macOS app hosts an SSH agent that asks the user before each signature. A forwarded agent or
malware running as the same user can no longer sign silently (threat model T-13, T-19).

In scope: the `Confirm` hook in `crates/ssh-agent`, an agent host in the Rust side of the app,
the prompt, the per-key setting, tests. Out of scope: the CLI agent (keeps V1 behaviour,
always-allow), iOS (no agent), biometric unlock of the vault (N5, ADR 0021), RSA keys (ADR 0008).

## 2. Architecture

```text
ssh ──unix socket──▶ ssh-agent crate (Rust, threads)        UrkeyKit (Swift)
                      ├ peer check (uid, pid, path)
                      ├ protocol parse
                      └ Confirm::confirm(&SignRequest) ───▶ SSHConfirmer (async → blocking bridge)
                                                             ├ grants (5 min, key + executable)
                                                             ├ prompt panel (AppKit, in the app target)
                                                             └ Touch ID (LAContext) if the key asks
```

Keys never cross the FFI. The agent lives in the app process, inside the Rust `Core` session:
it is fed from the unlocked vault in Rust (`Core` decrypts SSH items and builds `AgentKey`s,
exactly as `urk unlock` does in `crates/cli`), and Swift only sees fingerprints and titles
(`apple-ffi` rule, native-apps §1.4). Locking the session clears the agent in the same call
that wipes the `Core`, so a lock cannot leave keys behind.

## 3. `crates/ssh-agent` changes

```rust
/// Who is asking and for what. Plain data, no secrets.
pub struct SignRequest<'a> {
    pub key_blob: &'a [u8],
    pub fingerprint: &'a str,      // SHA256:… of the public key
    pub title: &'a str,            // the key's comment/title
    pub peer: PeerInfo,            // pid, executable path (hints, not verified)
    pub bind: Option<SessionBind>, // from session-bind@openssh.com, if sent
}

pub trait Confirm: Send + Sync {
    /// Blocks until the user decides. Called on the connection's own thread.
    fn confirm(&self, req: &SignRequest<'_>) -> Decision; // Allow | Deny
}
```

- `Agent::handle` gains a `peer: &PeerInfo` argument and the agent holds an `Arc<dyn Confirm>`
  (`Agent::with_confirm`); `Agent::new()` keeps `AlwaysAllow` so the CLI, the e2e script and
  every existing test behave as before.
- Only **sign** requests call `confirm`. List answers are not gated: the list shows titles and
  public keys only (same as today). A request is denied with `SSH_AGENT_FAILURE`, which `ssh`
  treats as "this key did not work" and moves to the next.
- **Peer info:** `LOCAL_PEERPID` (macOS `getsockopt(SOL_LOCAL, LOCAL_PEERPID)`, `nix` has
  `LocalPeerPid` on Apple targets) gives the pid; the executable path comes from
  `proc_pidpath`, which needs `libc` and `unsafe`. `ssh-agent` keeps `#![forbid(unsafe_code)]`:
  a small `PeerResolver` trait is passed in and the macOS implementation lives in `apple-ffi`
  (the crate that already holds the one ADR-approved `unsafe` exception). The resolver result
  is shown as "requested by", never as verified.
- **Session bind:** parse `session-bind@openssh.com` (extension message 27): host key, session
  id, `is_forwarding` flag. It lets the prompt say "forwarded from another machine" and name the
  destination host key's fingerprint (the host name is not in the message; show the fingerprint
  and, when `known_hosts` matching is later wanted, that is a separate feature).
- The signature path stays byte for byte what it is today; the hook only decides whether it runs.
- **App agent is vault-fed only:** `Add`, `Remove` and `RemoveAll` from a socket client are
  answered with failure when the app hosts the agent (`ClientMutations::Refuse` option, CLI uses
  `Allow`). Otherwise malware could add its own key, or `ssh-add -d` could remove the user's.
- Timeouts: the connection's read timeout (300 s) is unchanged; the confirm call itself is
  bounded by the confirmer (30 s, then Deny). A blocked `confirm` holds only its connection's
  thread; other connections keep working.

Tests (Rust, no UI): a fake `Confirm` that denies → sign returns failure and no signature
bytes; allows → a valid signature (verified with `ssh-key`); `confirm` is called once per sign,
never for list; a deny does not unload the key; mutation refusal; session-bind parsing
(valid, truncated, unknown extension); the existing real-`sshd` e2e (`cli_e2e.sh`) still passes
with `AlwaysAllow`.

## 4. `apple-ffi` and `client-core`

- `client-core`: `Core::agent_keys()` returns the loaded `AgentKey` set for items that have
  `agent.enabled` (already in the item schema, used by the CLI); `Core::lock()` drops them.
- `apple-ffi`: a UniFFI **callback interface** `SshConfirmer { fn confirm(request: SshRequestInfo) -> bool }`
  (foreign trait, implemented in Swift), `start_agent(socket_path, confirmer)` / `stop_agent()`,
  `agent_status()` (listening, loaded key count). `SshRequestInfo` carries title, fingerprint,
  peer pid and path, forwarding flag, bind fingerprint: no secrets, and a `Debug`-free guard is
  not needed (nothing secret), but it is still excluded from logs.
- The callback runs on a Rust connection thread and must block until the user decides. UniFFI
  callbacks are synchronous, so the Swift side bridges to async with a blocking wait on a
  semaphore signalled from the main-actor prompt. This is safe because the thread is never the
  main thread or a Swift concurrency executor thread (it is a plain `std::thread`).

## 5. Swift side

`UrkeyKit` (platform-neutral, no AppKit): `SSHAgentHost` (`listen()` without keys while locked, `start()` after an unlock,
`suspend()` on lock, `stop()` when the account leaves), `SSHConfirmPolicy` (the grant and per-key logic below), protocol
`SSHPrompter` (`func ask(_: SSHRequest) async -> SSHReply`). What the two dialogs decide is in `UrkeyAppModel`
(`SSHPromptModel`, `SSHUnlockModel`, `SSHUnlockCoordinator`); the AppKit panels live in the app target, behind `SSHPrompter`,
`SSHUnlockPresenting` and a `PresenceCheck` protocol, so another platform can supply its own (portability, native-apps §1.1a).

Policy, for each sign request, in order:
1. Key has "Confirm each use" **off** → allow, no prompt.
2. A live grant for (fingerprint, executable path) → allow, no prompt.
3. The application the request was started from is pre-approved for the key and the request is not forwarded
   → allow, no prompt. For a key that requires Touch ID only an approval that was given with the finger counts (`keysWithoutTouchID`) (R-SSH-8, ADR 0028; `SSHApplications.swift`,
   `MacApplicationIdentifier.swift`).
4. The vault was unlocked for this very request and it is not forwarded → allow, no prompt (ADR 0030). For a key that
   requires Touch ID only when it was unlocked with Touch ID.
5. Otherwise ask the prompter (30 s timeout = deny). If the key requires Touch ID, the same prompt asks for the finger
   (`PresenceCheck` on a `BiometricSurface`, `.deviceOwnerAuthenticationWithBiometrics`), the finger is the allow, and the policy denies
   a reply without it. "Allow for 5 minutes" stores a grant; "Always allow from <application>" stores an approval.
6. Grants live in memory only; they are cleared by **lock**, by quitting, and when the key is
   removed. Pending prompts are answered Deny on lock.

Prompt panel (original design, `docs/ux/design-principles.md`): a floating, non-activating
panel that does not steal typing focus from the terminal until clicked; it shows the key title
and fingerprint, "requested by <program> (pid)", "forwarded" when flagged, and the destination
fingerprint when sent. Buttons: **Deny** (red, the default), **Allow**, **Allow for 5 minutes**,
**Always allow from <application>**; with Touch ID the last two are checkboxes, at most one on. The panel opens in the middle of the screen
that has the mouse pointer.
Text says "requested by", not "verified" (ADR 0023). All strings say "UrKey".

**While locked** (ADR 0030): the Rust agent calls `Confirm::keys_needed` before it answers a list request, and before it refuses a
signature for a key it does not hold, never for a forwarded connection. Swift shows `SSHUnlockView`, unlocks, loads the keys and
answers how it was unlocked; the agent keeps that for the connection's next signature (once, 30 s) and passes it to the policy.
`BiometricSurface` pairs an `LAContext` with Apple's `LAAuthenticationView` before anything is asked, so that no system window
opens; the biometric key read (ADR 0021) uses the same context.

Settings › Security gets an **SSH agent** section: on/off, the socket path with a Copy button
and the `IdentityAgent` line for `~/.ssh/config`, loaded key count, and per key "Confirm each
use" (default on) and "Ask for Touch ID" (default off).

## 6. Where the per-key settings live

ADR 0023 says "per-key setting" without saying where. The item schema is shared with web and
CLI (`data-model.md`), and adding a field there is a spec change. **Proposed default:** keep both
settings **per device**, in the local profile keyed by key fingerprint. No schema change, no
sync, and a new device starts at the safe default (confirm on). The web app and CLI ignore them.
Cost: the choice is not shared between your Macs. Alternative: a synced item field (§8, Q-N3-1).

## 7. Testing and evidence

- Rust tests as in §3; `cargo test -p ssh-agent`, clippy, `cli_e2e.sh` unchanged and green.
- Swift (package tests, fakes, no UI): policy order, grant expiry via `ManualClock`, grant
  cleared on lock, pending prompt denied on lock, timeout denies, Touch ID failure denies,
  per-key off skips the prompt, default is confirm-on, Settings model.
- App-hosted: start the host on a temp socket with a fake prompter and speak the agent protocol
  to it from the test (list, sign allowed, sign denied).
- UI test (when the screen is available): one test that ssh-style signs through the socket
  and answers the panel with a button click; no screenshots (owner rule).
- Manual (owner, `manual-test.md`): real `ssh` prompts; Deny fails the signature; Allow
  succeeds; the program name shown matches; Touch ID per key; lock clears grants.
  R-SSH-5/7 move to ✅ for the code, with the manual rows left to the owner.

## 8. Work breakdown and questions

| # | Task | Done when |
|---|------|-----------|
| N3.1 ✅ | `Confirm` trait, `SignRequest`, `PeerInfo`, session-bind parsing, mutation refusal, tests | `cargo test -p ssh-agent`, clippy, `cli_e2e.sh` green. **Done as:** `confirm.rs`, `Agent::with_policy`/`insert`/`clear`/`handle_from`, `ClientKeys::Refuse`, `serve_with` (peer pid via `LOCAL_PEERPID`/`SO_PEERCRED`, program name through a `ProgramResolver` trait for N3.2); 9 new tests, `cli_e2e.sh` with real sshd green |
| N3.2 ✅ | `client-core` agent keys; `apple-ffi` callback interface, start/stop, macOS peer resolver | `cargo test`, Swift package tests on macOS + iOS sim. **Done as:** `Core::agent_keys()` in `client-core` (a key without a comment gets its item title); `AgentHost` + `SshConfirmer` callback + `SshRequestInfo` in `apple-ffi/src/agent.rs`; `apple-ffi`'s `Core.lock()` clears the attached agent. The program name is **not** resolved in Rust: Swift gets the pid and calls `proc_pidpath` itself, so no `unsafe` and no `ProgramResolver` is needed in `apple-ffi` (that trait in `ssh-agent` stays unused). Tests: 2 Rust, 1 Swift that signs through the real socket with a Swift confirmer; debug `apple.sh test` green on macOS + iOS simulator |
| N3.3 ✅ | UrkeyKit `SSHAgentHost`, policy, grants, per-device settings, tests | Swift tests above. **Done as:** `UrkeyKit/SSH/`: `SSHConfirmPolicy` (actor: settings → grant → prompt with 30 s timeout and lock denial → Touch ID; grants age on an injected elapsed-time reading, no timers), `SSHPrompter`/`PresenceCheck`/`ProcessNamer` protocols for the app, `SSHKeySettings` with `FileSSHSettingsStore` (`ssh-agent.json`, 0600, a damaged or newer file means the safe defaults), `SSHAgentHost` (`start()` after unlock, `stop()` on lock, `identityAgentLine`, blocking-callback bridge), `VaultContainer.agentSocket`, `CoreActor.loadAgentKeys`. 14 tests with fakes. Found and fixed a lost-wakeup race in `ManualClock` (a sleep cancelled just before it registered never ended) |
| N3.4 ✅ | App: prompt panel, Touch ID, Settings section, lock integration, one UI test, docs, PROGRESS | `scripts/apple.sh test` + `uitest` green; manual checklist rows added. **Done as:** `SSHAgentControlling`/`SSHAgentSetup` (UrkeyKit) and `VaultSessionProviding.sshAgent`; `AppModel` starts the agent after each unlock, stops it with the lock, reloads keys on edits and syncs; `SSHAgentSettingsModel` (7 model tests); app: `SSHPrompt.swift` (queued non-activating panel, Deny is the default button, Touch ID via `LAContext`, `proc_pidpath`), Settings › SSH tab, bootstrap wiring. UI test `SSHAgentUITests` imports a test key, reads the socket path from Settings, signs over the socket, answers Deny then Allow by clicks, then locks with a request pending (denied, socket gone). Findings: **Q-N3-4 verified**: the sandboxed app binds in its container and an unsandboxed client connects; the sandboxed UI-test runner cannot, so `UrkeyUITests` now has a non-sandboxed entitlements file; the container's Application Support path is too long for a socket with a longer user name, so the socket is `Library/urkey-agent.sock` (about 67 bytes; the App Group container when there is a team id) and a longer path is refused with a clear error |

Questions for the owner (default in bold; I proceed with the default if you do not object):
- **Q-N3-1** Where do per-key settings live? **Per device, local** (§6) · or a new synced item field.
- **Q-N3-2** Socket location (built as `<container>/Library/urkey-agent.sock`, see N3.4). ADR 0023 names the App Group container, which needs a team id
  (O-18). **App Group container with a team id; without one (current dev builds) fall back to
  `Application Support/urkey/app-agent.sock`**, a different file from the CLI agent's
  `agent.sock` so the two never fight over a path. Paths stay under the 103-byte limit.
  Note (2026-12-29): macOS refuses a sandboxed app any `chmod` of the App Group container itself, so the agent changes the
  mode of the socket's folder only when others have access to it. The container is 0700 already.
- **Q-N3-3** Should an external `ssh-add` be able to add keys to the app agent? **No** (§3): the
  app agent shows only vault keys.
- **Q-N3-4** App Sandbox: the app is sandboxed (N2). Binding a socket inside its own container
  and having an unsandboxed `ssh` connect to it works, but needs verifying on the Mac in N3.4;
  if the sandbox blocks `proc_pidpath` for other processes, the prompt shows the pid and the
  process name from `proc_name` only. **Default: show whatever the sandbox allows, never fail
  the request over a missing name.**

## 9. Risks

- The requesting process name is advisory: another same-user process can imitate a name
  (ADR 0023). The key title, fingerprint and the "forwarded" flag are the stronger signals.
- Prompt fatigue: "Allow for 5 minutes" is scoped to key + executable path and is cleared on
  lock. Pre-approved applications (ADR 0028) are the only thing remembered across launches.
- A blocked confirm must not wedge the app: it runs on a Rust connection thread, times out at
  30 s, and a lock denies it at once.
- `unsafe` for `proc_pidpath` stays in `apple-ffi` only (existing ADR 0019 exception); a
  one-line addition to that exception's scope is recorded in the change log when built.
