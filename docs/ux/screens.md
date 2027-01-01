# Screens, Flows and Components (v1)

Status: **Draft — awaiting review.**
Related: [`design-principles.md`](design-principles.md), [`../requirements/v1.md`](../requirements/v1.md),
[`../architecture/sync.md`](../architecture/sync.md) §10 (sync states).

## 1. Screen map

```mermaid
flowchart TD
  home[Homepage, web] --> start
  start[Welcome] --> create[Create account wizard]
  start --> signin[Sign in on this device]
  start --> recover[Recover with Recovery Key]
  create --> kit[Emergency Kit]
  kit --> vault
  signin --> vault[Vault: sidebar · list · detail]
  recover --> newkit[New Emergency Kit] --> vault
  lock[Lock screen] --> vault
  vault --> lock
  lock --> recover
  vault --> settings[Settings]
  settings --> security[Security]
  settings --> devices[Devices]
  settings --> activity[Activity]
  settings --> appearance[Appearance]
  settings --> about[About]
  vault --> attention[Needs attention]
  vault --> gen[Password generator]
```

Web addresses (owner request 2026-12-29): `/` is the homepage, `/#vault` is the vault (its lock screen, or the sign-in form). A bookmark or reload of
`/#vault` skips the homepage. Item ids and titles are never in the address.
When locked, every route renders the lock screen; the intended route is restored after unlock.

## 2. Layout

### 2.1 Desktop (≥ 1200 px) — three panes

```text
┌──────────────┬────────────────────────┬──────────────────────────────────────┐
│ urkey     🔒 │ 🔍 Search vault   (/)  │  [tile] GitHub                ★  ⋯   │
│              │ Sort: Title ▾   + New  │  Login · edited 2 days ago           │
│ All items    │────────────────────────│ ──────────────────────────────────── │
│ Favorites    │ [G] GitHub             │  username   alice            [Copy]  │
│              │     alice              │  password   ••••••••   [Reveal][Copy]│
│ Logins       │ [n] Home Wi-Fi         │  one-time   123 456  ◔ 18s   [Copy]  │
│ Secure Notes │     Router password…   │  website    github.com       [Open]  │
│ SSH Keys     │ [>] work-laptop        │ ──────────────────────────────────── │
│              │     ed25519 · SHA256:… │  notes                               │
│ TAGS         │                        │  …                                   │
│  work        │                        │                                      │
│              │                        │                       [Edit]         │
│ ⚠ Needs      │                        │                                      │
│   attention 1│                        │                                      │
│──────────────│                        │                                      │
│ ● Synced     │                        │                                      │
│ ⚙ Settings   │                        │                                      │
└──────────────┴────────────────────────┴──────────────────────────────────────┘
```
Sidebar 240 px, list 320–400 px (resizable), detail fills the rest (max content width 720 px). On the web, Settings, the generator and Needs
attention are one page beside the sidebar, without the list.

### 2.2 Tablet (768–1199 px)
Sidebar collapses to a 64 px icon rail (labels in tooltips; a button expands it as an overlay);
list + detail remain side by side.

### 2.3 Phone (< 768 px)
One pane at a time with a back button: list → detail. Search and **+ New** are pinned at the top
of the list. A bar at the bottom (web, like the tab bar of the iPhone app) has Vault, Generator, Attention (only when > 0), Settings and,
as a separate round button, Lock; it is hidden while an item is edited. Copy buttons stay at least 44 × 44 px.

## 3. Screens

Icons, button words and the one dialog pattern: [`ui-language.md`](ui-language.md).

Each screen lists its states; every state must exist in the UI and in tests (R-UX-3).

### 3.1 Welcome
"Create a new vault" (primary), "Sign in on this device", "Use a Recovery Key". One sentence on
what urkey is and that nothing readable leaves the device. macOS also has "No server? Keep it on this Mac only" (§3.15).

**Web: the landing page** (owner request 2026-12-25, `apps/web/src/landing/`). The homepage is the
product page with "Sign in on this device", "First time? Use a setup code" and "Use a Recovery Key" in a panel in its first view; "Sign in" is also in the header and at the end. The forms
(§3.2–3.5) open as their own screens and Back returns to the page.
- **Information only** (owner request 2026-12-29). The page is the same for everyone, also in a browser that holds a vault, and shows at once. It does not start the core worker,
  test the browser, or ask the server anything; `e2e/landing.spec.ts` checks that. All of that happens after a button is pressed: UrKey then opens the lock
  screen (§3.4) if this browser holds a vault, else the form, and only there says if it can't start and why. The setup form asks the server whether it needs a code (ADR 0027 §4).
  The one look at storage left is when a new release is waiting: the page must not take it by itself if there is a vault here (R-SEC-12).
- Going back to the homepage ends the worker and every key in it. The browser's Back does that from the forms and the lock screen, but never from an open vault or an Emergency Kit.
- Sections: zero knowledge (what the server never gets and what it can see), harvest now / decrypt later, the vault, one-time codes, where it runs, four places for the vault (hosted by UrKey, own Cloudflare, Docker, this device), the SSH agent, facts, recovery,
  a list of every feature by area, the source and release (GitHub links, version, running release hash), three steps to start. A shipped feature is added to that list in the same change. The section rhythm was planned with the owner's reference (a hosting company's home page); its art, text,
  fonts, logos and code are not used (R-UX-4).
- Each place for the vault shows its status: "By invitation" or "Available". "This device" is available in the Mac app only and says so; the synced
  folder is described as planned until ADR 0027 §3 is accepted and shipped.
- Under the four places, "Set it up, step by step" (owner request 2026-12-26, `landing/guides.tsx`): one tab per place with numbered steps, commands to
  copy, what you need, limits and a link to the full guide. Each guide starts with "Let your AI agent do it" (owner request 2026-12-26): a message to copy that points to
  `/agent-install.md` on the same site, which keeps passwords, keys and codes away from the agent. The one-line installer (`/install.sh`, also from the same site, never a raw GitHub address)
  installs the Mac app and, in guides with a server, `urk`. Commands and button names must match `README.md`, `docs/operations/` and the apps.
- **On a phone** (owner request 2026-12-26, `landing/PhoneLanding.tsx`; up to 639 px wide, or a touch screen up to 480 px high) the page has its own layout, about five screens
  long instead of 22. The words are the same (`landing/content.tsx`), so a claim or limit is never on one layout only. The first screen has all actions and the alpha note.
  Cards swipe sideways with the next one showing at the edge; details (what the server knows, how the key is made, why recorded data stays shut, every feature, the steps for each place, the release)
  open in a bottom sheet that closes with its button, a tap outside, a pull down, Escape or the phone's Back. After the first scroll a bar at the bottom shows Privacy, Features, Hosting, the
  pause button and "Sign in". Sheets use the browser's own `<dialog>`: no inline styles (CSP).
- "Zero knowledge" always comes with the list of metadata the server can see (threat model §7). "Post-quantum safe" is said of the vault encryption
  only (T-33), never of UrKey as a whole or of signing in, until ADR 0029 ships. The note that sign-in is not post-quantum was removed from the page
  (owner request 2026-12-26); `README.md` and the threat model still say it.
- Every claim must be true of the shipped code: no testimonials, customer logos or invented numbers. The page says that UrKey is
  an alpha for test data only; remove that at M2, not before.
- The Mac download is in the first view, on both layouts (owner request 2026-12-26). Links to the repository in the top bar carry GitHub's own mark, drawn inline.
- The GitHub repository (header, source section, footer), the current release with its Mac download, its license and the three setup guides in `docs/operations/` are the only outside links; they are plain links, so nothing loads from GitHub. The page says
  UrKey is open source under the MIT license (`LICENSE`, owner decision 2026-12-25), and shows the version, size and SHA-256 of the published Mac download (`landing/download.json`; a test keeps its version equal to the web app's).
- It is part of the app's own bundle: no third-party request, script, font or tracking, same CSP and release hash (R-SEC-11).
  Marketing content shares the vault's origin, so nothing may be added here that the vault itself could not have.
- New releases: the page updates itself, with one reload and no question (R-SEC-12), also when it stays open: it looks for one every minute while it is visible; the "Update now" banner is only for a browser that holds a vault.
  If the browser still uses the old release 3 seconds after the click, the banner says to close every UrKey tab and window and open UrKey again.
- **Pictures before words** (owner request 2026-12-26): each section leads with a diagram or picture (`scenes.tsx`), with one or two short sentences beside it. Diagrams:
  an item's way from the Mac through the server to the iPhone; recorded data and the quantum computer; copying from the vault; the generator; scanning a QR code and
  the 30-second countdown; one vault between the apps; a small map for each place; the SSH question; how the key is made (crypto §4.1). The limits stay in words:
  what the server can see, codes and passwords behind one lock, the alpha note. The feature list opens area by area.
- Motion: the headline changes four times and stops within 5 s. A diagram moves only while it is on screen, and one button (bottom left; in the bar on a phone) pauses all of them (WCAG 2.2.2).
  With reduced motion nothing moves and each diagram shows its finished state. Plain CSS, no library. Each diagram has a text description. Sample data only.

### 3.2 Create account wizard (R-ACC-1, R-ACC-2)
1. **Email** — what it is used for (sign-in only, no marketing).
2. **Master password** — field + strength meter (estimate, local only), confirm field. Warns
   below the policy (crypto §3.1); explains "we can't reset it for you; your Recovery Key can".
3. **Creating your keys** — progress (Argon2id ~1–2 s).
4. **Emergency Kit** (D-18) — shows sign-in address, email, **Secret Key** and **Recovery Key**
   with a short explanation of each. Actions: **Print…** (print-only page, rendered locally) and
   **Save as a text file**. To continue, the user types the last 4 characters of the Recovery Key
   (proves they saved it). Copy is offered only for the Secret Key.
5. **Done** — short tour (3 hints: search, copy, lock).

States: network error on submit (retry; nothing created until the server confirms), email already
used.

### 3.3 Sign in on this device (enrollment, crypto §7.4)

Native apps: the welcome screen shows the app version at the bottom: right on the Mac, centered on iPhone and iPad.
Native apps: §3.2, §3.3 and §3.5 end with **Use my own server** (off). Turned on, it shows **Server address** with one line under
it: what to enter, "UrKey server found", or what is wrong (native-apps.md §8.2, question 4).

Email → Secret Key (format-aware input: accepts with or without dashes, validates the check
character live) → master password → device name (prefilled "Chrome on macOS") → vault.
States: wrong combination (one generic message), rate limited, offline ("You need a connection to
add this device").

### 3.4 Lock screen (R-ACC-3, R-ACC-4)
Email shown, master password field, **Unlock**, link "Forgot your password? Use your Recovery Key"
(asks first: it removes the account from this device), link "Back to the homepage" (web).
Shows sync state (e.g. "Offline — your saved vault is available"). Unlock progress text.
States: wrong password (generic), "Your password was changed on another device — use the new
one", "Enter your new Secret Key" (after rotation elsewhere), revoked device (sync.md §8.3).

### 3.5 Recovery (R-REC-1, R-REC-2)
1. Email + Recovery Key.
2. Warning: "This signs out all your other devices and replaces your Secret Key and Recovery Key."
3. New master password (+ confirm).
4. New Emergency Kit (same confirmation as 3.2).
5. Offer: "Also change your vault key?" (recommended if you think someone else had access).
States: invalid key (generic), offline, rate limited.

### 3.6 Vault — sidebar
Sections: All items, Favorites, Logins, Secure Notes, SSH Keys, Tags (collapsible), Needs
attention (only when > 0, with count), Tools: Generator (Mac, §3.11). Footer: sync indicator (§4), and on the Mac the version ("v0.1.4", the build in its tooltip). Header: the app name as a text row
(no mark). Settings is not a sidebar button: it is in the app menu (⌘,) on the Mac and the Settings tab on
iOS. **Lock** is a toolbar button and ⌘L. Native apps: the window or navigation title is the fixed
category name ("Tagged" for any tag) and the subtitle the sync state, never decrypted text
([`native-ui-refresh.md`](native-ui-refresh.md) §3.8). While no item is open, the right side of the Mac window is an **overview**: the
number of items in the chosen vault, one card per type (a click shows that category), Needs attention, the four last edited items, New
login and Generator. It uses only what the list shows. On iPhone and iPad the categories live in the
title menu of the Vault tab, not a sidebar; above the items the three types stand as cards with their number (a tap shows that type, a
second tap all items). The web app has the Mac's overview.

### 3.7 Vault — item list (R-ITEM-3)
- Search filters as you type across title, username, URLs, tags (in-memory, local).
- Sort: Title (A–Z, with letter group headers) or Recently edited. On the Mac it is in the list's own header, beside the number of items.
- Row: type tile, title, subtitle (design-principles §3.3), "not synced yet" and "needs attention" icons.
- Empty states: new vault ("New login" + "Import an SSH key"), empty category
  ("No secure notes yet — + New note"), no search results ("No items match 'xyz'"). The native apps show an illustration above the new-vault and
  no-results text ([`brand.md`](brand.md) §5).

### 3.8 Vault — item detail (R-ITEM-4, R-ITEM-5)
- **Mac layout (native, 2026-11-29, native-ui-refresh.md "Item view and editor on the Mac"):** 60 pt tile and a large title with the type
  under it, Edit and More at the trailing end; one rounded field card (accent label above each value) for username, password (icon
  buttons for Reveal/Hide and Copy, an estimated strength word and ring once revealed), the one-time code and the websites with the host
  emphasised; notes in a card of their own; tags as chips; footer "Last edited <date>" expanding to "Added <date>". iPhone and iPad have the
  same rows in one group of the system's grouped form.
- Header: tile, title, favourite star, overflow menu (Duplicate, Delete). The tile shows the item's
  icon (ADR 0026) when it has one, else (logins) a letter tile, else the type glyph; list rows, search results and the menu bar
  popover do the same.
- Field rows: label, value, inline actions (Copy; Reveal for concealed; Open for URLs).
  Clicking a value copies it (same as the Copy button).
- TOTP row: current code grouped `123 456`, countdown ring, copy; turns amber in the last 5 s.
- SSH key: public key (Copy), fingerprint, key type, "Available to SSH agent" toggle, private
  key concealed with Reveal behind a confirmation ("Anyone who can see your screen can read it.").
- Footer: created/edited times, "Edited on <device name>", password history (collapsed).
- States: unsynced, in conflict (banner linking to resolution), unsupported schema (read-only
  banner), damaged.

### 3.8a Vaults (ADR 0031)
- **Mac, web:** a button at the top of the sidebar shows the chosen vault ("All vaults" at first) and opens the list: All
  vaults, Personal, the others by name, then "New vault…" and, for a chosen vault, "Rename vault…" and "Delete vault".
- **iPhone, iPad:** the same list under "Vaults" in the title menu; a chosen vault shows as a row above the items that
  takes it off again, like a tag.
- Categories, tags, counts and new items follow the chosen vault. It stays chosen over a lock (apps).
- A name sheet for new and rename: one field, the problem under it, "Create vault" / "Rename vault".
- The editor has a "Vault" choice, the item menu "Move to vault", and the item says "Login · Work", once there is a vault
  besides Personal.

### 3.9 Create / edit item
- **+ New** opens a type menu: Login, Secure Note, SSH Key.
- **Mac layout (native, 2026-11-29):** the 60 pt icon tile (display only in the alpha, see Icon) beside a large filled title field; a card with username and
  password (show/hide eye, generator wand), a website card (one address), an "Add more" disclosure for the one-time password (expanded
  when one exists), a notes card and a tags row with an "Add tag" pill. SSH key and note editors use the same chrome.
- Same layout as detail, fields become inputs; **Save** (Ctrl/⌘+Enter), **Cancel** (Esc, confirms
  if there are changes).
- Login password field has a generator button (opens §3.11 inline) and a strength hint.
- "Add one-time password": paste `otpauth://` URI, enter secret manually, or scan a QR image
  (decoded locally). Native apps (a sheet from the Login section): one field takes a setup link or a
  base32 secret (spaces, dashes and case ignored). Mac: choose a QR image file, paste a copied image
  (⌘V), or drop one on the sheet; no camera or screen capture. iPhone and iPad: scan with the camera
  (AVFoundation scanner; a denied or missing camera shows a message and the other
  routes stay), choose from Photos, or paste an image. The image is decoded on the device with Vision and
  never saved or sent. Once added, the row shows the live code (so it can be checked before saving), the
  issuer and account, an Advanced disclosure (algorithm, digits, period) and Remove. Invalid input gives
  one plain message that never repeats the input.
- **Icon** (login, native apps, ADR 0026). **Mac alpha (owner, 2026-12-25): the control is off;** the tile only shows
  the icon that was fetched by itself. The rest of this entry describes iPhone and iPad, and the Mac once it is back: the tile in the editor's title header (44 pt on iOS, 60 pt on the Mac) is the control, when
  creating and when editing. Mac: hovering dims it and shows a pencil. iPhone and iPad: a small pencil
  badge is always on it. It opens a menu (there is no fetch button: the site icon is fetched by itself ~3 s after the website stops changing): "Choose from collection…" (a sheet with a grid of 24
  built-in icons), "Choose image…" (Mac open panel, Photos on iOS), "Remove icon" (only with an icon).
  Under the header: that UrKey asks Google for the icon, or the website itself, and that Settings turns it off;
  and, after a failure, one plain line ("No icon found for this website.", "Couldn't reach the website.",
  "That website's icon is too large.", "Enter a website address first.", "That file isn't an image UrKey
  can use."); the current icon is kept. The icon is also fetched automatically while editing: once, about
  3 seconds after the website field stops changing (the tile shows a small progress indicator, then the
  icon; Save keeps it, Cancel drops it; Settings › General › "Fetch site icons automatically", on by
  default). It never replaces a chosen (image or collection) or removed icon, a failure is silent, and
  re-typing a URL already tried does not fetch again. The icon is stored in the encrypted item and syncs.
- **Letter tile:** a login without an icon shows the first letter of its title on a stable palette tint
  (display only, follows title edits, live in the editor header); notes and SSH keys keep the type glyph.
- "Add field" for custom fields (text, concealed, URL, email).
- Validation inline (data-model §1.7).

### 3.10 SSH key import (R-SSH-1)
Paste or drop a private key file → if encrypted, passphrase prompt → preview: type, fingerprint,
comment → title (prefilled from comment) → Save. Unsupported types are explained ("RSA keys can
be stored but not used by the SSH agent yet").

### 3.11 Password generator (R-ITEM-6)
Popover (from a password field) or standalone page. Tabs: **Random** (length slider 8–64,
toggles: digits, symbols, avoid look-alike characters) and **Passphrase** (words 4–10, separator,
capitalize). Live preview in mono, **Make another**, **Copy**, **Use this password** (when opened from a field).
Shows an estimated strength in bits.
The Mac has one small panel in the menu bar and the popover (value, strength, Copy, one line for the length, one for the switches), and a
page with the same parts, larger; the iPhone a form.
On its own: the Generator tab (iPhone), the sidebar's Generator page (Mac; an open item, a draft and the search are still there afterwards) and the
menu bar panel ([`menu-bar-quick-access.md`](menu-bar-quick-access.md)). The value is dropped on leaving it and on a lock.

### 3.12 Needs attention (sync.md §6–§7)
List of conflicts, failed changes and integrity problems. Conflict view: two columns ("This
device" / "Other device", changed fields highlighted, concealed values masked with per-field
reveal), actions **Keep both** (the main button: nothing is lost), **Keep this device's**, **Keep the other**. Native apps: a sheet with a
**Done** button in the toolbar (detented on iOS, one grouped list with the comparison below it; list beside
the comparison on the Mac). Nothing has a fixed height.

### 3.13 Settings
- **Security**: auto-lock (1, 5, 10, 30 min, 1 h; lock on sleep/hide toggle where supported),
  Change master password, Change Secret Key, Replace Recovery Key, Change vault key (each opens
  a dialog that explains impact first, then asks for the master password).
- **Devices** (R-DEV-1): list with name, platform, added, last active, "This device" badge,
  inactive badge (> 180 days); **Remove device** → confirm → offer "Also change your vault key"
  (R-DEV-3).
- **Activity**: security events (device added, password changed, recovery used, …).
- **Appearance**: theme (system / light / dark), density (comfortable / compact). Web only: the native
  apps follow the system appearance (`native-ui-refresh.md` Q-U4).
- **About**: version, build hash (to compare with published release hashes, R-SEC-11), licences.

### 3.14 Menu bar extra (macOS only)
A menu bar item with quick search and copy of logins, a locked prompt and Lock Now / Open UrKey / Settings / Quit.
Never shows a secret. Settings › General › Menu bar has its switch, an optional global shortcut and "Open UrKey at
login". Full spec: [`menu-bar-quick-access.md`](menu-bar-quick-access.md).

### 3.15 A vault on this Mac only (macOS, ADR 0027 §7)
- **Setup:** a warning that this Mac will have the only copy, then master password and repeat. No email. Then the Emergency Kit (§3.2).
- **Lock screen:** no email. "Forgot your password?" opens recovery on the Mac: Recovery Key → new password → new kit; every item stays.
  "I lost my Recovery Key too" leads to deleting the vault.
- **Vault:** the sync indicator says the vault is on this Mac only. A reminder above the list offers **Save a copy…** and **Not now** (R-STO-14).
- **Settings:** no Devices or Activity, no "Change vault key". "Delete this vault…" replaces signing out: type DELETE to confirm.
- **Unreadable vault:** "Try again" or delete it (typed). Setup, sign-in and recovery stay closed, so nothing is overwritten.

## 4. Global indicators

| Indicator | Where | States |
|-----------|-------|--------|
| Lock | Sidebar header button; document title | unlocked / locked |
| Sync | Sidebar footer (icon + text, live region) | Synced · Syncing… · Offline (n pending) · Needs attention · Sync error (Retry) · Update required |
| Security notices | Banner above the list | New device added · Password changed elsewhere · Integrity problem · Removed from account |
| Auto-lock | Lock screen | Locks silently; the lock screen then says "Locked after 10 minutes of inactivity" |

## 5. Keyboard shortcuts

Native Mac menu bar: File › New Login ⌘N, New Secure Note ⇧⌘N, New SSH Key ⌥⌘N; Edit › Find Items ⌘F;
Vault › Sort By, Needs Attention, Sync Now ⌘R, Lock ⌘L; UrKey › Settings ⌘,. Menu bar popover: ↑ ↓, Return (copy
password and close), ⌘U (copy username), ⌘T (copy one-time code), Esc, ⌘L; optional global Quick Access ⌥⌘\ (off by default; opens the panel wide, at Spotlight's place, with these keys listed). Every toolbar command is
also a menu command. On iPad the Vault menu has Lock ⌘L.

Single-key shortcuts work when focus is not in a text field (avoids clashing with browser
shortcuts); `?` shows the list.

| Key | Action |
|-----|--------|
| `/` or Ctrl/⌘+F | Focus search |
| ↑ / ↓, Enter | Move in list, open item |
| `n` | New item (type menu) |
| `e` | Edit selected item |
| `c` | Copy password (or primary concealed value) |
| `u` | Copy username |
| `t` | Copy one-time password |
| `r` | Reveal / hide password |
| `f` | Toggle favourite |
| `L` (Shift+L) | Lock now |
| Ctrl/⌘+Enter | Save (edit mode) |
| Esc | Cancel edit / close dialog / clear search |
| `?` | Shortcut help |

## 6. Component inventory

| Component | Notes |
|-----------|-------|
| `AppShell` | Three-pane layout, responsive behaviour (§2) |
| `Sidebar`, `SidebarItem`, `SyncIndicator`, `LockButton` | |
| `SearchField` | Debounce 0 (in-memory); clear button; `/` focus |
| `ItemList`, `ItemRow`, `TypeTile` | Virtualized for > 500 items; listbox semantics |
| `ItemDetail`, `FieldRow`, `ConcealedValue`, `CopyButton`, `RevealButton`, `TotpCode` | `ConcealedValue` owns masking + auto re-mask timer |
| `ItemEditor`, `FieldInput`, `PasswordInput`, `CustomFieldEditor`, `TotpSetup` | |
| `PasswordGenerator` | Popover and page variants |
| `SshKeyImport` | File drop + paste |
| `ConflictResolver` | |
| `Wizard`, `StepHeader`, `EmergencyKit` | `EmergencyKit` has a print stylesheet |
| `SecretKeyInput`, `RecoveryKeyInput` | Format-aware, check-character validation |
| `StrengthMeter` | Local estimate only |
| `Dialog`, `ConfirmDialog`, `Popover`, `Menu`, `Tooltip`, `Toast`, `Banner`, `EmptyState`, `Button`, `IconButton`, `TextField`, `Toggle`, `Tabs`, `Badge` | Thin wrappers over Radix primitives with urkey tokens |

## 7. How the UI talks to the core (D-17)

The WASM core runs in a **dedicated Web Worker** so Argon2id and re-encryption never freeze the
UI. The UI sends typed messages (`unlock`, `listItems`, `getItem`, `saveItem`, `copyField`,
`totp`, `generate`, `sync`, `lock`) and gets back display data only. Keys and session handles
live inside the worker. Copy goes through a `copyField(itemId, field)` call so the UI does not
need to hold the value longer than the clipboard write.

## 8. Acceptance for the UX phase
- Every screen and state above exists in component tests (Vitest + Testing
  Library) and is reachable in Playwright flows.
- axe: no serious/critical violations on any screen, light and dark.
- Layout checks at 1280, 1024, 768 and 390 px wide.
- Keyboard-only run-through of: create login, find and copy, edit, delete + undo, lock/unlock.
