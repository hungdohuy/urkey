# Menu bar quick access (macOS)

Status: **built 2026-11-28 on the proposed defaults** (owner request: "a menu bar item with quick access,
similar to 1Password's"). Owner checks: manual test §7 "Menu bar".
Related: [`native-ui-refresh.md`](native-ui-refresh.md), [`brand.md`](brand.md), [`screens.md`](screens.md),
`../architecture/native-apps.md`. HIG: menu bar extras, windows, keyboard shortcuts, accessibility.

## 1. What it is

A UrKey item in the macOS menu bar. Clicking it opens a small panel (`MenuBarController`: our own
`NSStatusItem` and a borderless, non-activating `NSPanel`) for the two things done most: find a login and copy its username,
password or one-time code, or jump to it in the main window. It never shows a secret.

## 2. Behaviour

| Area | Behaviour |
|------|-----------|
| Item | On by default. A template (monochrome) glyph, the brand mark's hexagon and keyhole (`MenuBarGlyph`, vector PDF, `scripts/brand/menubar-glyph.swift`), so macOS tints it for light and dark menu bars. The title and tooltip are the fixed word "UrKey", never decrypted text. |
| Locked | "UrKey is locked" under the locked picture. If biometric unlock is on and available, Apple's fingerprint is the picture and the sensor waits as soon as the panel is open ("Touch ID to unlock."), with **Use master password** below it for the main window. A finger that was not recognised: **Unlock with Touch ID** to try again. Otherwise **Unlock UrKey…** (brings the main window forward). The master password is never typed in the popover. |
| Unlocked | A search field (focused on open). Nothing is listed until something is typed (owner, 2026-12-30), and then no key copies anything either. Up to 8 matches sorted by title. A vault without logins says so. A row shows title and username (or host). Notes and SSH keys are not listed. |
| Row | Click on the row or Return: **Copy password** (or the username if there is no password). Buttons, if the login has the value: **Copy one-time code**, **Copy username**. The row and every icon of the panel have a tooltip, drawn by the panel (`PanelTip`): macOS shows its own only in the active app, and the panel does not activate UrKey. The ⋯ menu: Open in UrKey, Open Website (only if the login has a host). |
| Not ready | A picture, the next step and one button that opens the main window (`MenuBarSetupState`): "Set up UrKey" (Get Started), "Save your Emergency Kit", "This Mac was removed", otherwise "Open UrKey to continue". |
| Bottom bar | Unlocked: Open UrKey, then icons for the generator (⌘G), Lock Now (⌘L), Settings… and Quit UrKey, with tooltips. Locked or not ready: only Quit UrKey, because the main button already opens UrKey and Settings has nothing to show then. |
| Generator | The wand in the bottom bar (⌘G), unlocked only: the password generator in place of the search, with a value at once and **Copy**. The arrow or Esc goes back. |
| Keyboard | ↑ ↓ move the highlight. Return copies the password of the highlighted row (or the username if there is no password) and closes the panel, so that ⌘V pastes at once. ⌘U copies its username and ⌘T its one-time code; the panel stays open for the next value. A login without that value says so. If nothing was copied, Return leaves the panel open. A click on a row never closes it. The tooltips of the highlighted row name the keys. Esc closes. |
| Feedback | The copied login's own row lights up and says "Copied · clears in 30 s" for 3 s, with a check on the button if it was one (VoiceOver hears "Password copied…") (a generated password: beside the value); a failure is a line under the list. Announced to VoiceOver. It never contains a value. |
| Main window | Closing it does not quit while the menu bar item is shown (`applicationShouldTerminateAfterLastWindowClosed` is false). With its last window closed UrKey leaves the Dock and the app switcher too (`DockPresence`, owner, 2026-12-31): the item, the shortcut and the SSH agent go on. Open UrKey, or opening the app again from Finder or Spotlight, brings the window and the Dock icon back. Quit with Quit UrKey. With the item off the usual rule applies. Sessions, sheets and auto-lock are unchanged. |
| Open in UrKey | Resets the category to All items, opens the item through the vault's single open-item slot (`VaultModel.select`), reopens the window if it was closed and activates the app. |
| Open Website | Reads the item's first stored URL on demand and opens it with `NSWorkspace` only if it is `http` or `https` with a host. Anything else says "No website to open." |

## 3. Security rules (each has a test in `MenuBarModelTests`)

1. Rows are `MenuBarRow` values built from `ItemSummary` (id, title, username/host, flags). No password, TOTP
   secret or note ever enters the model or the view state.
2. Copy reveals on demand (`VaultData.reveal` / `totp`), passes the value to `ClipboardService.copy` (concealed type,
   auto-clear after 30 s) in the same call and drops it. The feedback text has no value.
3. Nothing works while locked: `refresh()` and every action check the phase first, and after the `await` again, so a
   lock that arrives mid-reveal wins and nothing is copied after the clipboard was cleared for the lock.
   The one value the panel may show is a freshly generated password (`MenuBarModel.generator`): the user is looking at it, it is in no
   item, and it goes with going back, a lock or the 30 s of rule 4.
4. Lock, auto-lock, sign-out and revocation call `MenuBarModel.discard()` (from `AppModel.discardUnlockedState`):
   query, rows, selection, message and biometric option are dropped. The popover also drops them 30 s after it lost
   focus (`popoverDidClose`, cancelled by `popoverDidOpen`).
5. Copying goes only through `ClipboardService`. Websites open only for `http`/`https`.
6. No decrypted data in the status item, its tooltip, notifications or logs.
7. Open in UrKey uses the one open-item slot, so there is never a second decrypted item.
8. Return, ⌘U and ⌘T copy only from rows that answer the query as it is typed now. Pressed before the search is done, they wait for it: the row
   still on screen belongs to an older query, and its password would be the wrong one, with no panel left to show it.

## 4. Settings (Settings › General › Menu bar)

| Setting | Default | Stored |
|---------|---------|--------|
| Show UrKey in the menu bar | **On** | `SettingsStore.menuBarEnabled` (`UserDefaults`). Dragging the item out of the menu bar (⌘-drag) also turns it off. |
| Quick Access shortcut | **Off**; ⌥⌘\ | `SettingsStore.quickAccessHotkey` (raw value or nil; the two earlier presets count as ⌥⌘\). Disabled while the menu bar item is off. |
| Open UrKey at login | **Off** | The system (`SMAppService.mainApp`), not our settings. |

**Quick Access shortcut** is optional. It uses Carbon `RegisterEventHotKey`: no Accessibility permission, works in
the sandbox. It registers only while the item is shown and the shortcut is on. macOS does not refuse a combination it uses itself,
it just keeps the key press, so UrKey looks it up first (`CopySymbolicHotKeys`). If the combination is taken, Settings says so and
nothing stays registered. Pressing it opens the panel where Spotlight opens (in the middle, a fifth of the way down, on the screen with
the mouse pointer) with the cursor in the search field; pressing it again closes it. There the panel is only a search bar (540 × 56) until
something is typed, with the glyph of the menu bar item and "UrKey" muted at its right end, so that it says which app is open. Then the results open below it: the rows show the website beside the username, and a line below them says what the
keys do: ↩ Copy password, ⌘U Copy username, ⌘T Copy one-time code. A click on a key does the same; what the highlighted login does not
have is dimmed. The bottom bar is left out; ⌘G and ⌘L work all the same. The unlock prompt and the
generator keep the small width. A click on the menu bar item opens the small panel below it. UrKey does not come to the front, so the app the user was in has the keyboard
again when the panel closes.

**Open at login** can fail in an ad-hoc signed build; Settings then shows "UrKey could not be set to open at login
in this build." and the switch shows the real state.

## 5. Accessibility

Every control has a label (rows: "Copy password for <title>", the menu: "More actions for <title>"); identifiers for
tests: `menubar.search`, `menubar.row.<i>`, `menubar.copyPassword.<i>`, `menubar.more.<i>`, `menubar.copyUsername`,
`menubar.copyPassword`, `menubar.copyCode`, `menubar.openInApp`, `menubar.openWebsite`, `menubar.lock`,
`menubar.open`, `menubar.settings`, `menubar.quit`, `menubar.unlock`, `menubar.unlockBiometric`, `menubar.locked`,
`menubar.empty`, `menubar.generator`, `menubar.generator.back`, `menubar.feedback`, `menubar.unavailable`, `menubar.signature`. Text uses text styles (Dynamic Type safe); a solid surface and the
`Theme` text colours, because macOS blends text on its see-through panel until it looks rough (so Reduce Transparency needs nothing); every action has a menu or keyboard path.

## 6. Tests

- `MenuBarModelTests` (38): states, summaries only, no retained secret, copy through the fake clipboard and its 30 s
  clear, lock and auto-lock clear everything, 30 s idle clear, Open in UrKey slot, URL schemes, locked popover and
  biometrics, settings persisted, shortcut register/unregister through a fake registrar (no real hotkey), taken
  shortcut, login item failure.
- `MenuBarKeysTests` (app-hosted) sends ⌘U, ⌘T and Return to the real panel view. `QuickAccessShortcutTests` (app-hosted) goes from the
  shortcut to the real panel: keyboard, place, size, closing, UrKey not in front.
- `scripts/apple.sh shots mac` renders the popover unlocked and locked, light and dark (offscreen, test data).
- `MenuBarUITests` drives the status item with XCUITest and skips with a recorded reason if the accessibility API
  cannot reach it.

## 7. Decisions and deviations

- 2026-12-30: our own menu bar item and panel instead of `MenuBarExtra`. The bridge that opened and closed it from code (a click on its
  button) does nothing on macOS 27: the button has no action any more, so the shortcut, Esc and Return did not work.
- 2026-12-30 (owner): the shortcut opens the panel at Spotlight's place, wider, with the keys written out, and only a short bar until
  something is typed. No recent logins any more, there or below the menu bar
  item, so UrKey no longer remembers which item was used last.
- 2027-01-01 (owner): the wide panel names UrKey; "Search logins" alone did not say which app was open. The glyph, not the logo.
- 2026-12-30 (owner): the shortcut is ⌥⌘\. ⌃⌥Space is the keyboard language switch of macOS, ⌘⇧\ the tab overview of Safari.
- The global shortcut is not tested by pressing keys: `QuickAccessShortcutTests` registers it for real and sends the event that macOS
  sends for it.
- Only logins are listed (notes and SSH keys have nothing to copy here).
- Menu bar settings are in the Settings window, which is empty while locked, so they cannot be changed from the lock
  screen (as all other settings).
- 2026-12-26 (owner: "make it cleaner"): pictures and one main button instead of a grey symbol, a slim bottom bar instead
  of the menu list, a highlight under the pointer, and a panel as tall as its rows (no scroll view; at most 8 rows).
- 2026-12-30 (owner: "it shows a lot"): 3 recent logins instead of 8 with the favourites first; copy buttons in the row instead of in the ⋯ menu.
- 2026-12-30 (owner: "build both"): Return closes the panel after copying; ⌘U and ⌘T.
