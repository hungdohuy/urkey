# Synced-folder storage (draft)

Status: **Draft for ADR 0027** (proposed, not built; target V1.2). Related: [`sync.md`](sync.md)
(server protocol, conflict rules reused here), [`data-model.md`](data-model.md) §2 (records),
ADR 0017 (export format), crypto design §6–§7.

A vault can live in a folder that some other service syncs between the user's devices (iCloud
Drive, Dropbox, OneDrive, Syncthing, a NAS share). UrKey only reads and writes files there; it never
talks to the sync service. This document defines the folder format and how clients sync through it.

## 1. Goals and limits

Same goals as `sync.md` §1: devices converge, **no edit is silently lost**, offline works, every
step is safe to repeat. Additional constraints:

- The sync service may deliver files in any order, late, or partly downloaded, and may expose a
  file before its bytes are complete.
- Two devices may write at the same time; there is no lock and no central counter.
- Anyone with write access to the folder can delete, replace or roll back files. They cannot read or
  forge items or keys (AEAD with bound AAD, crypto §7.2), so the design aims to **detect** what it
  can and never accept forged content.
- No new cryptography: only the existing containers (0x01 unlock envelope, 0x02 recovery envelope,
  0x03 DEK wrap, 0x04 payload, 0x05 tombstone) and SHA-256 for file identity.

## 2. Layout

```text
<chosen folder>/<name>.urkeyvault/
  format.json                         {"format":"urkey-folder","version":1}
  keyset/<keyset_version>-<hash8>.json
  items/<item_id b64u>/<revision>-<hash8>.rec
  devices/<device_id b64u>.json
  moved.json                          (only after the vault moved elsewhere, ADR 0027 §5)
```

`<hash8>` is the first 8 bytes (base64url) of the SHA-256 of the file's bytes, so two devices never
pick the same file name for different content, and a file name tells readers which bytes to expect.

**Write-once rule.** Item and keyset files are created once and never modified. A writer writes
`.<random>.tmp` in the same directory, then renames it to its final name. Readers ignore names that
start with `.`, sync-service artefacts (`*.icloud` placeholders trigger a download request; files
whose names do not match the patterns above are ignored and counted in diagnostics).
`devices/<id>.json` is the one exception: only its own device writes it, so it may be replaced.

## 3. File contents

### 3.1 Item record file (`.rec`, JSON, base64url binary fields)
```json
{
  "format": "urkey-folder-record", "version": 1,
  "item_id": "…", "revision": 7, "vmk_id": "…",
  "dek_wrap": "<container 0x03>", "body": "<container 0x04 or 0x05>",
  "supersedes": ["<sha256 of a record file>", "…"],
  "written_by": "<device_id>", "written_at": 1764400000000
}
```
- `dek_wrap` and `body` are exactly the server's record fields; the AAD rules are unchanged.
- `supersedes` lists the record files this one replaces: the version it was edited from, plus any
  conflicting versions it resolves (§4.3). Empty for a new item.
- `supersedes`, `written_by` and `written_at` are **not authenticated** (they sit outside the AEAD).
  Changing them can only hide a version or create a false conflict, which someone with folder
  access can already do by deleting or copying files.

### 3.2 Keyset file
```json
{
  "format": "urkey-folder-keyset", "version": 1,
  "account_id": "…", "keyset_version": 3,
  "kdf_salt": "…", "kdf_params": "…", "vmk_id": "…",
  "unlock_env": "<0x01>", "recovery_env": "<0x02>",
  "auth_pk": "…", "rauth_pk": "…",
  "reason": "created | password_changed | secret_key_rotated | recovery_used | recovery_key_rotated | vmk_rotated",
  "supersedes": ["<sha256 of a keyset file>"],
  "written_by": "<device_id>", "written_at": 1764400000000
}
```
The envelopes authenticate themselves when opened; a changed salt, parameters or envelope simply
fails to unlock (uniform error). `auth_pk` and `rauth_pk` are kept so the vault can move to a server
(ADR 0027 §5).

### 3.3 Device file (informational)
`{device_id, name, platform, client_version, created_at, last_seen_at}`. It drives the device list
and the "new device" notice. It grants nothing and cannot be enforced (ADR 0027 §6).

## 4. Current state: heads

### 4.1 Heads
For one item, a **head** is a valid record file that no other valid record file of that item
supersedes. Normally there is exactly one head: the current version.

A file is **valid** when its JSON decodes, its `item_id` matches its directory, its `vmk_id` is a
VMK the device can open, `dek_wrap` and `body` authenticate with AAD for that item and revision, and
its revision is not below this device's known revision for the item (`sync.md` §7 step 3).

### 4.2 Choosing the current version
If an item has several heads (two devices edited it offline), every device picks the same winner:
1. the highest `revision`;
2. then an edit over a tombstone (a delete never silently removes an edit; `sync.md` §6.2);
3. then the smallest SHA-256 of the file bytes.

The winner is the current version. Every other head is a **conflict** and is shown with the existing
choices ("Keep this version / Keep the other / Keep both", `sync.md` §6.3) on **any** device.

### 4.3 Writing
- **Edit or delete:** new revision = (highest revision among the item's heads) + 1; `supersedes` =
  [the winner]. Conflicting heads stay conflicts.
- **Resolve a conflict:** write a new revision whose `supersedes` lists the winner **and** every head
  the user resolved, so they stop being heads everywhere. "Keep both" also writes the copy as a new
  item with `conflict_of`.
- **New item:** revision 1, `supersedes` empty, random 16-byte `item_id` as today.

### 4.4 Cleaning up
Any device may delete a record file that a valid head (directly or through a chain) supersedes, once
the superseding file has been readable for 24 hours (so slow devices see the chain). Tombstone heads
older than 90 days (by `written_at`) may be deleted together with the item directory, as on the
server. Files that fail validation are never deleted automatically.

## 5. Keys and key changes

- The current keyset is the head of `keyset/` by the same rules as §4 (highest `keyset_version`,
  then smallest hash). `keyset_version` must never be lower than this device's high-water mark;
  a lower one is the "older data" warning of `sync.md` §7.
- **Password / Secret Key change, Recovery Key rotation, recovery:** the device writes a new keyset
  file (version + 1) superseding the current one. There is no step-up signature: the master password
  (or Recovery Key) is what proves the right to do it. If two devices change keys concurrently, the
  loser is told plainly that its change was not applied (blocking notice), because a silently lost
  password change would lock the user out.
- **Vault key rotation (`vmk_rotated`):** the device writes every live item again under the new VMK
  (revision + 1, superseding the old file) **first**, and the new keyset **last**. Readers that see
  a record with an unknown `vmk_id` keep it pending until the keyset arrives; readers that have the
  new keyset but not yet all rewritten records keep using their cached old VMK for the old ones and
  wait. A device that never had the old VMK shows "still syncing" until the rewrite has arrived.
- **Security notices** on other devices are derived from the keyset `reason` and from new device
  files (`device_enrolled`). There is no revocation event.

## 6. Partly downloaded files

A file that fails to decode or authenticate is treated as **not ready** for 10 minutes from when this
device first saw it (it may still be downloading), and retried on every sync. After that it is
**quarantined** with the "integrity problem" notice of `sync.md` §7; it is never used and never
deleted automatically. On Apple platforms reads go through `NSFileCoordinator` and request downloads
of evicted files (`startDownloadingUbiquitousItem`).

## 7. Sync loop (client)
1. Request downloads of evicted files; list `keyset/`, `items/`, `devices/`, `moved.json`.
2. If `moved.json` exists: stop writing, keep local data and pending edits, tell the user where the
   vault went (ADR 0027 §5).
3. Load the current keyset (§5); handle a key change as `sync.md` §8.4 does.
4. For each item directory whose listing changed since last time: validate new files, compute heads,
   update the local store and the conflicts list.
5. Write pending local edits (§4.3), one file per change.
6. Clean up (§4.4); refresh this device's file (at most every 5 minutes).

Triggers: app launch, unlock, foreground, every 60 s while unlocked and in the foreground, a folder
change notification (`NSFilePresenter` / FSEvents), and after a local edit.

## 8. Tests (to write with the build)
- Two and three simulated devices over one temporary directory: concurrent edits, edit vs delete,
  conflict resolution on a third device, new item on both.
- Reordered and delayed delivery (a harness that hides files from one device for a while).
- Partly written files and truncated files (not ready, then quarantined).
- Rollback: an older keyset or an older record restored by "the provider" → warning, no data loss.
- Vault key rotation interrupted half way, then resumed by another device.
- Forged files: wrong item id, swapped bodies between items, changed revision → rejected.
- Move: server → folder, folder → server (gated), this device → folder; late edit in the old
  location shown as "left behind".
- Apple: placeholder files, bookmark loss (folder moved or permission revoked) → clear error.

## 9. Open questions for the owner
1. **Default location on Apple devices:** the app's own iCloud Drive container (needs the team id,
   O-18) with "Choose folder…" for others, as drafted — or always ask?
2. **Concurrent key change:** a blocking "your change was not applied" notice, as drafted — or refuse
   key changes while another device's unsynced keyset might exist (cannot be known reliably)?
3. **Clean-up delay** of 24 hours and **not-ready** window of 10 minutes: acceptable defaults?
