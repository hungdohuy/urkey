# UI language: icons, words and dialogs

One meaning has one icon and one set of words on the web, the Mac and the iPhone/iPad. Owner request 2026-12-28;
"Lucide everywhere" chosen by the owner the same day. This page wins over older mentions of SF Symbols or button labels in the
other `docs/ux/` files.

In code: web `apps/web/src/ui/icons.ts`, native `apps/apple/Shared/AppIcon.swift`. Both name icons by **meaning**, so screens never
pick a drawing themselves. A new meaning gets a row here first.

## 1. Icons

All icons UrKey chooses are [Lucide](https://lucide.dev/icons/) (ISC, some parts MIT), version pinned in `apps/web/package.json`.
Names below are Lucide's current names.

| Meaning | Lucide icon | Where |
|---------|-------------|-------|
| All items | `folder` | Sidebar, title menu |
| Favorite (off / on) | `star` / `star` filled | Sidebar, item, list row |
| Login, key, password | `key-round` | Sidebar, type tile, Vault tab, key fields |
| Username | `user-round` | Its copy button in a menu bar row |
| One-time code | `timer` | Its copy button in a menu bar row |
| Secure Note | `file-text` | Sidebar, type tile |
| SSH Key, SSH | `square-terminal` | Sidebar, type tile, Settings |
| Tag | `tag` | Sidebar, title menu |
| Vault (a group of items) | `layers` | Sidebar, title menu |
| Move to a vault | `arrow-right-left` | Item menu |
| Choose one of several | `chevrons-up-down` | Vault button |
| New, add | `plus` | Toolbar, editors |
| Edit, rename | `pencil` | Item, icon editor |
| Delete, remove for good | `trash` | Item menu, editors |
| Remove a tag, clear, close | `x` | Tag chips, filters, dialogs |
| More actions | `ellipsis` | Item, menu bar rows |
| Copy | `copy` | Every copy button, copy countdown. Where several stand side by side (menu bar rows), the icon of the value instead, with "Copy username" as tooltip |
| Paste a picture | `clipboard-paste` | One-time password editor |
| Done, copied, valid | `check` (small) / `circle-check` (with a message) | Copied fields, notes, copy buttons |
| Not complete yet | `circle-ellipsis` | Secret Key field |
| Show / hide a secret | `eye` / `eye-off` | Password fields, item fields |
| Generate a password, Generator | `wand-sparkles` | Editor, sidebar, tab, menu bar |
| Make another one, sync now | `refresh-cw` | Generator, sync button |
| Search | `search` | Search fields we draw |
| Sort | `arrow-up-down` | List toolbar |
| Open a website | `external-link` | Item |
| Settings, General | `settings` | Sidebar, tab, Settings |
| Security | `shield-check` | Settings |
| AutoFill | `text-cursor-input` | Settings (iPhone, iPad) |
| Devices | `monitor-smartphone` | Settings |
| Activity | `rotate-ccw-clock` | Settings |
| Appearance | `sun-moon` | Settings (web) |
| About, a note | `info` | Settings, info banner |
| Backup | `hard-drive` | Settings, backup reminder |
| Lock, locked | `lock` | Toolbar, sidebar, locked Settings |
| Needs attention, a warning | `triangle-exclamation-point` | Sidebar, rows, warning banner |
| An error, an item that cannot be shown | `circle-exclamation-point` | Error banner, field errors, type tile |
| Synced / not synced yet, offline / sync failed | `cloud-check` / `cloud-off` / `cloud-exclamation-point` | Sync status, list rows |
| On this device only | `laptop` | Sync status |
| Import | `upload` | SSH key import |
| Save to a file | `download` | Emergency Kit, export |
| Print | `printer` | Emergency Kit |
| Quit | `power` | Menu bar panel |
| Choose a picture | `image` | One-time password editor |
| Scan a QR code | `scan-qr-code` | One-time password editor |
| Nothing here | `inbox` | Empty lists without an illustration |
| Back | `arrow-left` | Web screens, menu bar generator |
| Opens / unfolds | `chevron-right` / `chevron-down` | Rows, menus |

**Built-in item icons** (ADR 0026) are Lucide drawings too. Their ids in the vault do not change; icons that were picked earlier are
stored as pictures and keep their old look.

**Not Lucide:** Face ID and Touch ID (Apple's own symbols, as Apple requires), icons the system draws itself (back, the search tab,
the sidebar button, share sheets), GitHub's mark on links to the repository, our illustrations and the shield mark.

Rules:
- Icons are drawn with Lucide's 2 px line, never filled, except a favorite's star.
- An icon-only button always has a label for screen readers and a tooltip on web and Mac; the label is the button's words from §2.
- Native menu entries take their icon from `Button(_:icon:)` or `Label(_:icon:)`, never from a decorative `Image`: iOS then hides the
  whole entry from VoiceOver, not only the icon.
- The main action of the vault, "New", shows its icon and the word in the accent colour on web and Mac; the iPhone's bar has room for
  the icon only. Rows of the New, row and item menus have their icon in front of the words, the same one as in the sidebar.
- State is never shown by colour or icon alone: words go with it.
- **Native files are generated.** `node scripts/brand/lucide-icons.mjs` reads the version the web app pins and writes symbol images
  into `apps/apple/Shared/Lucide.xcassets` (and a few for the Live Activity). They scale with Dynamic Type and take the tint like
  Apple's symbols. Never edit or add them by hand. After a Lucide upgrade run it again.
- Licence: `apps/apple/Shared/Lucide-LICENSE.txt` is inside the apps, and `apps/web/public/lucide-license.txt` on the web.

## 2. Words

1. **Verb first, then the thing:** "Copy password", "Remove device". One verb alone only when the thing is right there ("Edit",
   "Save", "Copy").
2. **Same action, same words**, on every platform. Only the device word changes: "this device" on the web, "this Mac", "this iPhone"
   or "this iPad" in the apps.
3. **Sentence case** everywhere. Two exceptions: names (Secure Note, SSH Key, Secret Key, Recovery Key, Emergency Kit) and the macOS
   menu bar and its menus, which use title case as Apple asks ("Sync Now").
4. **"…"** at the end when the app needs more from the user before it acts: a file, a password, a name, a typed word. Not for a plain
   yes/no confirmation.
5. **While it works** the button says so and cannot be pressed: "Saving…", "Unlocking…".
6. **Remove or delete:** *delete* destroys the thing everywhere; *remove* takes it away from here (a device, an account on this Mac, a
   tag, an app).
7. Errors say what happened and what to do, and never which secret was wrong.

| Action | Words |
|--------|-------|
| Start | "Create a new vault", "Sign in on this device", "First time? Use a setup code", "Use a Recovery Key", "Back to the homepage" (web) |
| Finish setting up | "Create vault", "Sign in", after a recovery "Replace my keys" |
| Forgotten password | "Forgot your password? Use your Recovery Key" |
| Emergency Kit | "Print…", "Save as a text file…" |
| First item | "New login" |
| Filters | "All items", "Favorites", "Logins", "Secure Notes", "SSH Keys", "Tags" |
| Vaults | "All vaults", "Personal", "New vault…", "Rename vault…", "Delete vault", "Move to vault" |
| Item | "Edit", "Delete", "Open website", "Copy username", "Reveal password" / "Hide password" |
| Password field | "Show" / "Hide" and the field's name: "Show master password", "Hide Secret Key" |
| Editor | "Save", "Cancel", "Generate a password", "Import a private key…" |
| Generator | "Copy", "Make another", "Use this password" |
| Lock, sync | "Lock now", "Sync now" |
| Two versions | "Keep both", "Keep this device's", "Keep the other" |
| Keys | "Change master password…", "Change Secret Key…", "Replace Recovery Key…", "Change vault key…" |
| Backup | "Export an encrypted copy…", "Restore from an export…" |
| Devices | "Rename…", "Remove" |
| Leave | "Remove account from this device" |
| About | "Open source licenses" |

## 3. Dialogs

Every modal, sheet, alert and confirmation has the same parts, in this order:

1. **Title.** A confirmation asks a question that names the action and the thing: "Delete this item?". A form is named after its
   button: "Change master password".
2. **One or two short sentences**: what is lost or changes, and what stays. A dialog that destroys something always says what is lost
   and whether it can be undone.
3. **Fields**, if any, and the error next to them.
4. **Buttons.** The confirm button repeats the action: "Delete item", never "OK", "Yes" or "Continue". The other one is "Cancel", or
   "Keep editing" where "Cancel" could be misread. A dialog with nothing to decide has one button, "Done" or "Close".

| | Web | Mac, iPhone, iPad |
|---|-----|-------------------|
| Component | `ConfirmDialog`, or `Modal` for forms | `confirmDialog` (a system alert, so both buttons always show), or a sheet for forms |
| Button order | Cancel, then confirm at the right end | The system decides |
| Destructive confirm | Solid red | `role: .destructive` |
| Escape, click outside | Cancel | Cancel |
| First focus | Cancel when destructive, else the first field | The system decides; a sheet focuses its first field |
| Screen reader role | `alertdialog` for confirmations | System |

Never act at once on: deleting an item, throwing away edits, removing a device or an account, deleting a vault, accepting data from
the server over this device's, or revealing a private key. Copying, locking and syncing never ask.

| Dialog | What it says | Confirm |
|--------|--------------|---------|
| Delete this item? (web: once per session, then Undo is enough) | Your other devices delete it at their next sync. Web: You can undo this for a few seconds. Apps: You can't undo this. | Delete item |
| Delete the vault “Work”? | Its 3 items are kept and moved to Personal. You can't undo this. | Delete vault |
| Discard your changes? (Cancel, opening another item or tab; not a lock, which always goes ahead) | What you changed here is not saved and will be lost. | Discard changes / Keep editing |
| Reveal the private key? | Anyone who can see your screen can read it. | Reveal private key (not red) |
| Remove "name"? | It is signed out and can no longer sync. It may still have a copy of your vault, so change the vault key if it was lost. | Remove device |
| Remove this account from this device? (also after another device removed this one) | Everything UrKey saved here is deleted. Changes that did not sync are lost. The vault stays on the server and your other devices. | Remove account |
| The same, from the lock screen | The same, then: sign in again with your Recovery Key. | Remove and use Recovery Key |
| Accept the server's data? | Only if you trust the server again. Newer items that only this device has are kept; items deleted since can come back. | Accept and resync |
| Delete this vault? | It exists only on this Mac. Type DELETE. | Delete vault |
| Fill on a different website? | This login is for a, not b. | Fill anyway |

The SSH approval panel is a security question from another program, not a confirmation of something the user started. It keeps its own
buttons: "Deny" (red, and what Return does), "Allow", "Allow for 5 minutes", "Always allow from <app>". When the key requires Touch ID there are
no Allow buttons: the text says "Touch ID to sign with “…”" and the finger is the answer. The two longer choices are then checkboxes, one at
most, chosen before touching; "Always allow from <app>" says below it that the app no longer needs Touch ID. While UrKey is locked the panel is "Unlock UrKey for SSH?" with
Touch ID, the master password, "Cancel" and "Unlock and allow". One request never opens two windows (ADR 0030).

Both panels open in the middle of the screen and have one layout, centered: a 64 pt picture, the question, one line that says what answers it, a card with who asks and which
keys, then the buttons across the full width. **While Touch ID waits, Apple's fingerprint is that picture**, in the same place, without a box
or a second illustration.
