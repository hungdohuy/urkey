# 0030. The SSH agent asks to unlock, and each request shows one dialog

- Status: **Accepted** (owner approved 2026-12-29 as built, O-32). Amends ADR 0023 and ADR 0028, which stay in force for everything else.
- Date: 2026-12-29
- Requirements: R-SSH-9 (new), R-SSH-3, R-SSH-5, R-SSH-7. Related: ADR 0021, ADR 0025, threat model T-13, T-19, T-35.

## Context
While locked, the Mac app closed its agent socket. `ssh` and `git` then failed with "Permission denied (publickey)", and nothing said
that UrKey was only locked. And a key with "Also require Touch ID" asked twice: UrKey's Allow panel, then a system Touch ID window.

## Decision
**The agent keeps listening while the vault is locked, without any key.** A lock still wipes the keys and the five-minute grants and denies
waiting requests, as before. When a program asks for keys, UrKey shows one dialog that names it (program, application, server key) and
takes Touch ID or the master password. After the unlock the same request goes on; nobody has to run the command again.

**One request, one dialog.** What it asks follows the key's own settings:

| Setting of the key | Vault open | Vault locked |
|--|--|--|
| "Ask before each use" off | no dialog | unlock only |
| "Ask before each use" on | Allow | unlocking is also the allow, for this one request |
| "Also require Touch ID" on | the finger is the allow, inside the dialog | unlocking with the finger is the allow. After the **password** the finger is still asked: a password does not replace it |

- **An unlock counts as the allow** only for the connection the dialog named, for one signature, within 30 seconds. It gives no
  five-minute grant and pre-approves nothing. Unlocking in UrKey's main window meanwhile lets the request go on, but it is then asked as usual.
- **Touch ID is inside the dialog**, with Apple's own view (`LAAuthenticationView`). The policy refuses an allow for such a key unless the
  dialog reports a recognised finger. No sensor means deny, as before.
- **When the dialog does not appear** and a locked agent just answers that it has no keys: the connection is forwarded from another machine,
  or its announcement cannot be read; the Mac's screen is locked or another user is in front; a new Secret Key must be typed first.
- **No answer in 60 seconds, or Cancel, is a refusal.** After it the agent stays quiet for 30 seconds, so a tool that tries again and again
  cannot keep raising the dialog. Requests that arrive while it is open wait for the same unlock and are then asked as usual.
- Wrong passwords count and wait as on the lock screen (ADR 0025), with the same uniform message.
- UrKey must be running. The CLI agent (`urk agent`) is unchanged.

## Alternatives considered
- **A notification that UrKey is locked:** the command has failed by then and must be run again.
- **Bringing up the main window:** takes the terminal away and cannot say who asks.
- **Asking Allow after the unlock too:** what the owner asked to get rid of. The dialog names the same facts except the key (below).
- **Counting the password as Touch ID:** the setting says that a finger is required.
- **Unlocking for forwarded requests:** a remote machine could raise a password dialog on this Mac.

## Consequences
- **The key is not known yet** when the unlock dialog appears: `ssh` asks for the list first. The dialog says "an SSH key" and shows the server
  key. To always see which key is used, turn on "Also require Touch ID" and unlock with the password, or unlock before running `ssh`.
- **Any program of the same user can raise a dialog that takes the master password** (T-35). It cannot read what is typed, but people get used to
  such a dialog, and another program could draw a similar one. Touch ID avoids typing; whoever is unsure cancels and unlocks in UrKey itself.
- A background tool (an editor that fetches every few minutes) can raise the dialog while the vault is locked.
- The socket exists while locked: a local program can tell that UrKey is running, not what is in the vault.
- "Allow for 5 minutes" with Touch ID is a checkbox set before touching.

## Questions answered by the owner (2026-12-29)
1. Does unlocking count as the allow for that one request? **Yes.**
2. After a password unlock, does a key with "Also require Touch ID" still ask for the finger? **Yes.**
3. Should there be a switch in Settings › SSH to never ask while locked? **No switch.**
