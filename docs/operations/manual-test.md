# Manual test checklist (owner)

Use **test data only** (no real passwords) until M2. Start everything with:

```bash
./scripts/dev.sh dev --fresh      # API :8787 + app http://localhost:5173, empty local database
```

Tick each item, and note anything odd in an issue or tell Claude. Items marked **(auto)** are also
covered by `scripts/dev.sh e2e`, so a failure here means the difference is your browser or OS.

## 1. Web app (http://localhost:5173)

- [ ] Create a vault: email → master password → Emergency Kit → type the last 4 characters → vault opens **(auto)**
- [ ] Save the Emergency Kit text somewhere for this test (Secret Key `UK1-…`, Recovery Key `UKR1-…`)
- [ ] Add a **Login** with a generated password; the password is masked until you click Reveal **(auto)**
- [ ] Copy the password; the field lights up and says so, and a note says the browser can't clear the clipboard
- [ ] Add a one-time code (paste `otpauth://totp/Test:me?secret=JBSWY3DPEHPK3PXP&issuer=Test`); a 6-digit code counts down **(auto)**
- [ ] Add a **Secure Note** and an **SSH Key** (import a test key: `ssh-keygen -t ed25519 -f /tmp/k -N ""`)
- [ ] Search finds items by title and username; the keyboard shortcuts work (`/` search, `Shift+L` lock)
- [ ] Lock, then unlock with a wrong password: one generic message; the correct password unlocks **(auto)**
- [ ] Auto-lock: set Settings › Security › Lock after 1 minute, leave the tab idle, and check it locks
- [ ] Settings › Backup: export, then restore into a second account (another browser profile) **(auto)**
- [ ] Settings › Appearance: light and dark themes are both readable
- [ ] Narrow the window to phone width: the panes collapse and everything stays reachable (R-UX-1)

## 2. Second device and sync

Use a second browser or a private window as "device 2".

- [ ] Device 2: "Sign in on this device" with email + Secret Key + password; it sees the items **(auto)**
- [ ] Edit an item on device 1 → Sync now on device 2 shows the change
- [ ] Conflict: go offline on both (DevTools › Network › Offline), edit the same item differently, go
      online, then sync both. "Needs attention" offers server / this device / keep both
- [ ] Device 1 sees a notice in Settings › Activity that device 2 signed in (R-DEV-2)
- [ ] Device 1 › Settings › Devices › Remove device 2 → device 2 shows "This device was removed" **(auto, CLI)**

## 3. Key changes and recovery

- [ ] Change the master password; the other device asks for the new one after it syncs **(auto)**
- [ ] Change the vault key; all items stay readable on both devices **(auto)**
- [ ] Recovery on a new browser profile: "Use a Recovery Key" → set a new password → new Emergency
      Kit; the old devices are signed out **(auto)**

## 4. Production build (security headers, offline)

```bash
./scripts/dev.sh preview          # http://localhost:4173
```

- [ ] DevTools › Console shows no CSP or Trusted Types errors while you use the app **(auto)**
- [ ] Settings › About shows a release hash, and it matches `apps/web/.cloudflare/output/v1/workers/default/assets/release.json`
- [ ] Turn the network off and reload: the app loads and unlocks offline; items are readable **(auto)**
- [ ] Rebuild after a code change and reload, with a vault in the browser: an "Update now" banner waits for your approval (R-SEC-12)

## 5. CLI and SSH agent (macOS: also covers O-6)

```bash
./scripts/dev.sh cli init --server http://localhost:8787
./scripts/dev.sh cli login --email <your test email>    # password + Secret Key from the kit
./scripts/dev.sh cli item list
./scripts/dev.sh cli item get "<title>" --field password
```

- [ ] `item list` shows what the web app created (Rust ↔ WASM interop) **(auto)**
- [ ] `./scripts/dev.sh cli item copy "<title>"` → paste works; after 30 s the clipboard is empty
      (and if you copy something else meanwhile, it is left alone) (R-ITEM-7)
- [ ] macOS: the first run asks for Keychain access for `dev.urkey`; after you allow it, no
      Secret Key file exists in the profile directory (ADR 0006)
- [ ] `./scripts/dev.sh cli agent run` in one terminal; in another, `./scripts/dev.sh cli unlock --minutes 5`
- [ ] `SSH_AUTH_SOCK=<socket from 'urk agent status'> ssh-add -l` lists the vault's SSH key
- [ ] `ssh` or `git` to a host that trusts that key works through the agent
- [ ] `./scripts/dev.sh cli lock` → `ssh-add -l` shows no identities **(auto)**
- [ ] macOS: `urk agent install` installs the launchd agent; after you log out and back in, the agent runs
- [ ] `./scripts/dev.sh cli export --out /tmp/test.urkey-export`; the file is mode 600 and contains no
      readable item text **(auto)**

## 6. iPhone (covers O-4)

Only after deployment (O-8), because the PWA needs HTTPS:
- [ ] Add to Home Screen, then create or sign in
- [ ] Time the unlock (Argon2id). Under about 2 s is the target in the crypto spec (§4.2). Note the
      model and the time in PROGRESS.md.

## 7. macOS app (V1.1; covers R-MAC-2/4/5 evidence)

`scripts/apple.sh app`, then open `target/apple/DerivedData-Dev/Build/Products/Debug/Urkey.app`
(with `./scripts/dev.sh dev` running). Test data only. This is "UrKey Dev" (`dev.urkey.app.dev`): it has its own data and cannot open
the vault of an installed UrKey. Do not use the app in `DerivedData-Urkey` or one run from Xcode for this: with a team in
`Local.xcconfig` those share the data of the installed app. The automated suite already covers the flows
(`scripts/apple.sh test`, `e2e`, `uitest`); these are the checks that need a person or a team-signed build:
- [ ] Look at every screen in light and dark mode (System Settings › Appearance, or Settings › General in
      the app): text is readable, nothing is cut off at the smallest window size.
- [ ] Copy a password; paste it elsewhere; after 30 s paste again: the clipboard is empty. Copy something
      else in between: the clipboard is left alone (R-MAC-5).
- [ ] With a clipboard manager running, a copied password is not recorded (it honours
      `org.nspasteboard.ConcealedType`).
- [ ] Put the Mac to sleep, lock the screen (⌃⌘Q) and switch user: each time the vault is locked when you
      return, with the matching reason on the lock screen (R-MAC-4).
- [ ] Quit with ⌘Q while unlocked, reopen: the lock screen shows; nothing readable is in the window title.
- [ ] A **team-signed build** (copy `apps/apple/Config/Local.xcconfig.example` to `Local.xcconfig`, set your
      team id): run `scripts/apple.sh uitest`, then in Keychain Access look at the items of service
      `dev.urkey.app`: accessibility is "when unlocked, this device only" and they are not synced (R-MAC-2).
- [ ] **SSH agent (R-SSH-5/7):** unlock, open Settings › SSH, copy the `IdentityAgent` line into a host entry of
      `~/.ssh/config`, add an SSH key to the vault (or use one with "Offer to the SSH agent" on), then
      `ssh <host>` from Terminal: the UrKey prompt appears without taking typing focus, names the key and
      `ssh` (with its pid); **Deny** fails the login, **Allow** signs; "Allow for 5 minutes" skips the prompt
      for the same key and program only. First time from Terminal macOS may ask to let it access data from
      another app: note whether it does. A request while you do not answer for 30 s fails.
- [ ] **Pre-approved applications (R-SSH-8, ADR 0028):** from Terminal or Ghostty, `ssh <host>`: the prompt says
      "Started from <app>". Choose **Always allow from <app>**; the next `ssh`, `git push` and signed commit from it
      do not ask, one from another app does. Settings › SSH lists the app: limit it to one key, then Remove it, and it
      asks again. `ssh -A <host>` and using the agent *on that host* always asks. Lock and unlock: the approval is kept.
      Add an app with **Add application…**. iTerm with session restoration on is expected to keep asking.
- [ ] SSH agent with "Also require Touch ID" on: the prompt itself asks for the finger and **no second window** appears; a
      touch signs, Deny fails the signature, a wrong finger offers "Try Touch ID again". With "Allow for 5 minutes" checked first, the next
      use does not ask. With "Always allow from <app>" checked first, later uses from that app never ask, also after a lock, and Settings › SSH says
      "Without Touch ID: <key>"; turn "Also require Touch ID" off and on, and it asks again. The panel opens in the middle of the screen. Lock the vault (⌘L) during a prompt: the prompt closes and the request fails.
- [ ] **SSH while locked (R-SSH-9, ADR 0030):** lock UrKey, `ssh <host>`: one dialog names `ssh` and the terminal. Touch ID (signed build with
      biometric unlock on) or the master password unlocks, and the login goes on without a second question. With "Also require Touch ID" on and
      the password typed, the finger is still asked. Cancel fails the login, and another `ssh` within 30 s fails without a dialog. A wrong
      password keeps the dialog open. With the Mac's screen locked no dialog waits behind it. `ssh -A <host>`, lock, then `ssh-add -l` on
      that host: no dialog, no keys.
- [ ] **One-time password in the editor (screens §3.9):** New › Login › Add one-time password. Paste
      `otpauth://totp/Example:demo@example.test?secret=JBSWY3DPEHPK3PXP&issuer=Example`: a 6-digit code with
      "Example · demo@example.test" appears and counts; compare it with `oathtool -b JBSWY3DPEHPK3PXP` (or any
      authenticator with that secret). Remove, then add by typing the secret as `jbsw y3dp-ehpk 3pxp`. Make a QR image of
      the link (any QR generator, test secret only), then add it three ways: Choose QR image…, copy the image and Paste
      QR image (or ⌘V in the sheet), and drag the image file onto the sheet. "Advanced" changes digits, period and
      algorithm and the code follows. A QR image without a code, or a bad link, shows one plain message. Save; the
      detail shows the code, and editing the item keeps it. There is no camera or screen capture on the Mac, by design.
- [ ] Settings › Devices: the other devices are listed; removing one signs it out at its next sync.
- [ ] **Menu bar** (`docs/ux/menu-bar-quick-access.md`): a UrKey glyph is in the menu bar. Check it in a light and a
      dark menu bar and on a busy wallpaper (it must be tinted by macOS, not a coloured icon). Click it: before setup it says
      "Set up UrKey" and Get Started opens the window; unlocked, the
      search field has the cursor and nothing is listed; type a name, ↑ ↓ move, ⌘U copies the username and ⌘T the one-time code ("Copied · clears in 30 s"), Return copies
      the password and closes the panel (paste it once, it is gone after 30 s), ⋯ has Open in UrKey / Open Website, Esc closes.
      Lock (⌘L) while it is open: it turns into "UrKey is locked". Locked, there is no search; with Touch ID on, a
      touch unlocks without a click ("Use master password" brings the window forward with the field); otherwise Unlock UrKey… brings the window forward.
- [ ] Close the main window with the menu bar item shown: UrKey keeps running (item stays) and its Dock icon goes; Open UrKey, or opening it
      from Spotlight, reopens the window with the icon; copy a password, close the window and quit from the menu bar: the clipboard is empty; Quit UrKey quits. Turn "Show UrKey in the menu bar" off: the item disappears and closing the window
      quits again.
- [ ] Quick Access shortcut (Settings › General): off by default. Choose ⌥⌘\, press it from another app, also in full screen and on a second display: the
      short search bar opens in the middle, where Spotlight does, with the cursor in it (locked: the unlock prompt). Type: the results and the keys open below it. From a password field in Safari: shortcut, type a name, Return, ⌘V fills
      the field without a click. Press the shortcut twice: the panel closes again. Set it to Off: nothing
      happens any more. Drag the item out of the menu bar with ⌘: the switch in Settings is off.
- [ ] "Open UrKey at login": turn it on, log out and in, UrKey starts (in an ad-hoc build the switch may refuse, then a
      message appears; with a signed build it must work). Turn it off again.
- [ ] **A vault on this Mac only** (ADR 0027 §7; test data, and only when no other vault is on this Mac): Welcome › "No server? Keep it on
      this Mac only". Turn Wi-Fi off, create it, add two items, save a copy from the reminder. Quit and reopen, unlock. Lock, "Forgot your
      password?", use the Recovery Key: both items are still there, and the old password no longer opens the vault. Settings › Security ›
      Delete this vault…: it needs DELETE typed. Create a new one and restore the copy with the password and Secret Key it was made with.

## 8. iPhone and iPad app (V1.1; covers R-IOS-1/2/3/4/6 evidence, O-23)

Needs a **team-signed device build** (`apps/apple/Config/Local.xcconfig`, O-18); the simulator cannot show the
system AutoFill sheet. Test data only. The automated suites already cover the screens and the extension's
logic (`scripts/apple.sh ios`, `uitest --ios`, `test`); these need a person and a device:
- [ ] Create a new vault on the iPhone, lock (button), unlock; background the app: it locks after the chosen time
      ("Immediately" locks as soon as you leave); the app switcher shows only the cover, never a vault screen (R-IOS-6).
- [ ] Lock the phone and unlock it: UrKey is locked.
- [ ] Settings › Passwords › Password Options: turn on UrKey. In Safari open a login page of a saved site:
      the keyboard bar offers UrKey; tapping it asks for the master password (every time), then lists the matching
      logins first; picking one fills username and password (R-IOS-2). A one-time-code field offers a code.
- [ ] "Show all logins" and pick a login for another site: the prompt names both sites and asks before filling.
- [ ] Close the sheet during the unlock: nothing is filled and, back in UrKey, the vault is still locked.
- [ ] **Time the unlock in the extension and note the model** (Argon2id). If it is killed or shows "Open UrKey to
      unlock", write down the device and the free-memory figure: this decides O-23 (ADR 0022 fallback: biometric only).
- [ ] Settings › AutoFill: with Quick fill **on**, a login on a saved site appears as a suggestion above the
      keyboard before you tap the field; turn it **off**, sign out, revoke the device from another device: the
      suggestions are gone (R-IOS-4).
- [ ] Emergency Kit: "Print…" and "Save as a text file…" (into Files) work; there is no share sheet.
- [ ] iPad: the vault shows columns; iPhone: a stack. Revoke this device from another one: the screen says
      unsynced changes will be lost (no export on iOS).
- [ ] **One-time password QR (needs a real iPhone; the simulator has no camera):** make a QR code of
      `otpauth://totp/Example:demo@example.test?secret=JBSWY3DPEHPK3PXP&issuer=Example` (test secret only) and show it
      on another screen. New › Login › Add one-time password › Scan QR code: the first time iOS asks for camera
      access with "UrKey uses the camera only to scan a one-time-password QR code. Nothing is saved or sent."; pointing at
      the code fills the code and closes the sheet. Deny the permission (Settings › UrKey › Camera) and scan again: the
      sheet says access is off and offers Open Settings, and Choose from Photos / paste still work. Also try Choose from
      Photos (a screenshot of the QR) and Paste QR image. In the simulator, Scan QR code shows "The camera isn't
      available on this device".

**Copy countdown Live Activity** (`docs/ux/live-activity.md`; needs a real iPhone, 14 Pro or later for the island):
- [ ] First copy asks "Allow Live Activities from UrKey?"; Allow. Copy a password: the field lights up and says "Clears in 30 s" and,
      after you leave the app, the island shows the copy symbol and a countdown; long-press it: "Password copied",
      "Clears in 0:2x", a ring and **Clear now**. It never shows an item name.
- [ ] Tap **Clear now**: the island disappears and pasting gives nothing. Copy something else in another app first, then
      Clear now on a later UrKey copy: your other copy stays.
- [ ] Copy a one-time code ("One-time code copied") and a generated password ("Password copied").
- [ ] Lock the phone while it runs: the lock-screen banner has the same text and button. Let it run out: it ends by itself at 0:00.
- [ ] Copy, then lock the vault (Lock button): the activity ends. A second copy while one runs replaces it (no second activity).
- [ ] Force-quit the app during a countdown, reopen: no stale activity remains. Turn Live Activities off in Settings, then UrKey: copying works, no island.

## 9. Biometric unlock (V1.1 N5; covers R-MAC-3, R-IOS-5, O-24)

Needs a **team-signed build** on a Touch ID Mac and a Face ID / Touch ID iPhone (O-18). Test data only. The
automated suites use a fake biometric; these need the real sensor:
- [ ] Settings › Security › Unlock with Touch ID / Face ID: turning it on asks for the master password (a wrong
      one does not enable it); lock; iPhone: the lock screen offers the button and prompts once by itself; Mac: the
      fingerprint is in place of the password field and a touch unlocks without a click or a system window. A successful scan opens the vault.
- [ ] Mac: with another app in front, or behind the Mac's own lock screen, a touch does not unlock UrKey; back in UrKey it
      does. "Use master password" (or Return) shows the field; a wrong finger offers "Try Touch ID again".
- [ ] Cancel the system prompt: nothing is deleted, the password field works, and the prompt does not repeat on its own.
- [ ] Too many failed scans (system lockout): the password still unlocks; the setting stays on.
- [ ] Add or remove a fingerprint / face (enrolment change): the next attempt turns the setting off with the notice
      and the master password unlocks.
- [ ] In a biometric session, change the password, Replace Recovery Key and Export: each asks for the master password
      first ("Enter your master password to continue."); items can still be viewed, edited and synced.
- [ ] Restart the device, unlock the device with its passcode, then open UrKey: biometric unlock asks for the master
      password once (boot-time rule) and then works again; **note how often a plain app launch or a clock change
      causes an unexpected password prompt** (the `kern.boottime` risk R-4 in `biometric-unlock.md`).
- [ ] Leave it unused for more than 14 days (or set the clock forward): the master password is asked and Touch ID /
      Face ID is re-armed after the password unlock.
- [ ] iPhone AutoFill (Safari or an app): the sheet shows "Unlock with Face ID" above the password field; a scan fills
      the login quickly (no Argon2id wait); with biometrics failing the password path still works.
- [ ] Sign out, revoke this device from another device, start a recovery: afterwards biometric unlock is gone.

## 10. Unlock attempt throttling (V1.1, ADR 0025; proposed)

- [ ] Mac and iPhone: lock the app and type a wrong master password 5 times: each time "Couldn't unlock. Check your
      master password." After the 5th the message becomes "Too many attempts. Try again in 0:30.", counts down every
      second, the password field and Unlock are disabled, "Forgot your password?" still works.
- [ ] Wait it out: the field enables again and takes focus; one more wrong password waits 1:00, then 2:00, 5:00, 15:00,
      15:00. The right password after a wait unlocks and clears the count (5 free attempts again).
- [ ] During a wait, quit and reopen the app (and restart the Mac): the countdown continues, it does not start over.
      Change the clock back while the app runs: the wait is not shortened.
- [ ] With biometric unlock on, during a wait: Touch ID / Face ID still unlocks; afterwards lock again: the wait is
      still there (a biometric unlock does not reset it).
- [ ] iPhone: type wrong passwords in the AutoFill sheet: the app's lock screen shows the same wait and vice versa.
      No Argon2id pause happens while waiting (the sheet answers at once).
- [ ] VoiceOver: the remaining time is announced when the wait starts, each minute, at 30 s, 10 s and at the end, not
      every second.
- [ ] Settings › export / new Recovery Key in a Face ID session with wrong passwords in the "Master password needed"
      sheet: the same wait and countdown appear there.

## 11. Item icons (V1.1, ADR 0026; proposed)

- [ ] Mac: new login, title "GitHub", website `https://github.com`: the tile shows a letter ("G") that changes as
      the title is typed. Stop typing the website: about 3 seconds later a small progress indicator and then the
      site's icon on the tile; Save: the icon shows in the header, list row, search results and menu bar popover.
      Cancel instead: nothing is stored. Typing more characters restarts the 3 seconds.
- [ ] Edit an existing login without touching the website: nothing is fetched. Change the website: after 3 seconds a
      new icon replaces a fetched one, but never a collection or chosen image; re-typing an address already tried
      does not fetch again. A site without an icon leaves the letter tile and shows no message.
- [ ] Settings › General › "Fetch site icons automatically" off: typing a website fetches nothing.
      iPhone: pencil badge on the tile (in the Mac alpha the tile is display only). There is no fetch button: with the
      switch off nothing is fetched (choose from the collection or an image instead).
- [ ] An unreachable address (`https://no-such-site.invalid`): the menu fetch shows "Couldn't reach the website." and
      keeps the current icon.
- [ ] (iPhone) "Remove icon" in the editor, then retype the website: no automatic fetch brings it back.
- [ ] A site with a square icon (for example `https://github.com` or a site of your own): the picture has round corners in
      the list, the item and the editor.
- [ ] Turn Wi-Fi off (or block UrKey), then type a website: the small progress indicator ends within 10 seconds, typing
      and Save work all the while.
- [ ] Watch with Little Snitch or `nettop`: UrKey contacts Google (`www.google.com`, `*.gstatic.com`), and the site only when
      Google has no icon, about 3 seconds after you stop typing its
      address in the editor (even if you cancel) or on a menu fetch; saving, syncing and unlocking contact nothing.
- [ ] (iPhone) "Choose from collection…": pick several; each becomes the tile and survives Save and a sync. "Choose image…"
      with a large photo, a transparent PNG, a GIF and a text file: the text file is refused with the plain message.
- [ ] Sync: the icon appears on the other device (iPhone or web, which keeps it unchanged); edit the item on the
      web app and the icon is still there.
- [ ] Dark appearance and large Dynamic Type: icons sit on a white tile with a thin border and are not clipped.

## 12. Vaults (ADR 0031)

- [ ] Sidebar button › "New vault…" › "Work": it is chosen and empty. "personal" and "WORK" are refused as names.
- [ ] New login while Work is chosen: the editor says Work; after Save it is in Work and not in Personal.
- [ ] Item menu and right click › "Move to vault" moves a note and an SSH key; `ssh` still offers the key.
- [ ] Lock and unlock: Work is still chosen. Another device shows the vault and its items after a sync.
- [ ] Rename it, then delete it: the dialog gives the number of items, and they are in Personal afterwards.
- [ ] iPhone: the same from the title menu; the row "Vault: Work" above the items goes back to all.

## Fake demo account (Mac and iOS apps)

A populated test account without typing anything in: 33 items in Personal, Work, Family and Travel, and an empty vault. Logins
with icons, tags, favourites, weak and strong passwords, several websites, very long and non-ASCII texts, two accounts for one
site, own fields and old passwords (the web app shows those two); one-time codes of every kind (6 to 8 digits, 15 to 60 s,
SHA-1/256/512); notes; SSH keys (throwaway keys generated at seed time), some not offered to ssh; three more devices, one of them
removed; and security events. `target/test-account.txt` lists all of it and says how to make a conflict. All data is fake (example.test /
example.com, "test-only" passwords); never put real credentials in it.

```bash
./scripts/dev.sh api              # tab 1: the local API on :8787 (keep it running)
./scripts/dev.sh seed             # tab 2: creates the account; prints only the path target/test-account.txt
./scripts/dev.sh mac --no-server  # tab 2: builds and opens the macOS app against the running API
```

Or, on the Mac, without signing in by hand: `./scripts/dev.sh mac --demo` starts the API unless it runs, seeds an account unless
there is one, builds UrKey Dev, and opens it signed in and unlocked. It happens once per start: after a lock, type the master
password. After a new `seed`, the same command changes to the new account. A demo start has its own files, and keeps the fake
keys there in plain files, not in the Keychain, which would ask for the login password after every build: never sign in to
anything but test accounts in it. Only UrKey Dev has this code (`URKEY_DEV_APP`), it takes
only a seeded account on `http://localhost:8787`, and the build of the public app fails if the code is in it.

To test signing in: in the app choose "Sign in on this Mac" (or iPhone) and enter the server, email, master password and Secret Key from
`target/test-account.txt` (git-ignored; mode 0600). The same file holds the Recovery Key:

- **Secret Key flow**: sign in on a second device (or after "Sign out") using email, master password
  and the Secret Key; a wrong Secret Key must give the one generic sign-in error.
- **Recovery Key flow**: choose "Use a Recovery Key", enter the email and the Recovery Key, then set a
  new password. This signs the other devices out and issues a new Secret Key and Recovery Key, so seed
  again for a fresh account afterwards.

Each `seed` run creates a new account (`demo-<timestamp>@example.test`), and account creation is
rate-limited (10/hour/IP). `./scripts/dev.sh api --fresh` wipes all local data. Without a running API,
`scripts/apple.sh seed --debug` starts a throwaway Worker on :8787 (it refuses if the port is busy;
set `URKEY_SEED_API=http://localhost:8787` to use the running one).

## When you're done

Stop with Ctrl-C (or `./scripts/dev.sh stop`). Tell Claude which items failed. Passing sections
let the matching PROGRESS.md items be closed (O-6 for section 5 on a Mac, O-12 for the
layout check, O-4 for section 6).
