# Menu bar quick access (macOS)

Status: **built 2026-11-28 on the proposed defaults** (owner request: "a menu bar item with quick access,
similar to 1Password's"). Owner checks: manual test §7 "Menu bar".
Related: [`native-ui-refresh.md`](native-ui-refresh.md), [`brand.md`](brand.md), [`screens.md`](screens.md),
`../architecture/native-apps.md`. HIG: menu bar extras, windows, keyboard shortcuts, accessibility.

## 1. What it is

A UrKey item in the macOS menu bar. Clicking it opens a small window (SwiftUI `MenuBarExtra`,
`.menuBarExtraStyle(.window)`) for the two things done most: find a login and copy its username,
password or one-time code, or jump to it in the main window. It never shows a secret.

## 2. Behaviour

| Area | Behaviour |
|------|-----------|
| Item | On by default. A template (monochrome) glyph, the brand mark's hexagon and keyhole (`MenuBarGlyph`, vector PDF, `scripts/brand/menubar-glyph.swift`), so macOS tints it for light and dark menu bars. The title and tooltip are the fixed word "UrKey", never decrypted text. |
| Locked | "UrKey is locked" under the locked picture. If biometric unlock is on and available, Apple's fingerprint is the picture and the sensor waits as soon as the panel is open ("Touch ID to unlock."), with **Use master password** below it for the main window. A finger that was not recognised: **Unlock with Touch ID** to try again. Otherwise **Unlock UrKey…** (brings the main window forward). The master password is never typed in the popover. |
| Unlocked | A search field (focused on open). Before anything is typed, **Recent**: the 3 logins used or edited last (owner, 2026-12-30). While searching: up to 8 matches sorted by title. "Used" means that something of it was copied, here or in the main window, or its website was opened from here. The app remembers that by item id in memory only: it outlives a lock, not a quit. A row shows title and username (or host). Notes and SSH keys are not listed. |
| Row | Click on the row or Return: **Copy password** (or the username if there is no password). Buttons, if the login has the value: **Copy one-time code**, **Copy username**. The row and every icon of the panel have a tooltip, drawn by the panel (`PanelTip`): macOS shows its own only in the active app, and the panel does not activate UrKey. The ⋯ menu: Open in UrKey, Open Website (only if the login has a host). |
| Not ready | A picture, the next step and one button that opens the main window (`MenuBarSetupState`): "Set up UrKey" (Get Started), "Save your Emergency Kit", "This Mac was removed", otherwise "Open UrKey to continue". |
| Bottom bar | Unlocked: Open UrKey, then icons for the generator (⌘G), Lock Now (⌘L), Settings… and Quit UrKey, with tooltips. Locked or not ready: only Quit UrKey, because the main button already opens UrKey and Settings has nothing to show then. |
| Generator | The wand in the bottom bar (⌘G), unlocked only: the password generator in place of the search, with a value at once and **Copy**. The arrow or Esc goes back. |
| Keyboard | ↑ ↓ move the highlight, Return copies the password of the highlighted row, Esc closes. |
| Feedback | The copied login's own row lights up and says "Copied · clears in 30 s" for 3 s, with a check on the button if it was one (VoiceOver hears "Password copied…") (a generated password: beside the value); a failure is a line under the list. Announced to VoiceOver. It never contains a value. |
| Main window | Closing it does not quit while the menu bar item is shown (`applicationShouldTerminateAfterLastWindowClosed` is false); quit with Quit UrKey. With the item off the usual rule applies. Sessions, sheets and auto-lock are unchanged. |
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

## 4. Settings (Settings › General › Menu bar)

| Setting | Default | Stored |
|---------|---------|--------|
| Show UrKey in the menu bar | **On** | `SettingsStore.menuBarEnabled` (`UserDefaults`). Dragging the item out of the menu bar (⌘-drag) also turns it off. |
| Quick Access shortcut | **Off**; presets ⌃⌥Space and ⌘⇧\ | `SettingsStore.quickAccessHotkey` (raw value or nil). Disabled while the menu bar item is off. |
| Open UrKey at login | **Off** | The system (`SMAppService.mainApp`), not our settings. |

**Quick Access shortcut** is optional. It uses Carbon `RegisterEventHotKey`: no Accessibility permission, works in
the sandbox. It registers only while the item is shown and a preset is chosen. If macOS refuses (the combination
is taken) Settings says so and nothing stays registered. Pressing it opens the popover (locked: the unlock prompt)
by clicking the status item's button, because `MenuBarExtra` has no "open" call (the item is found by its window
class name; if that ever changes the shortcut does nothing, the item still works). The app is activated first so
the search field takes the keyboard.

**Open at login** can fail in an ad-hoc signed build; Settings then shows "UrKey could not be set to open at login
in this build." and the switch shows the real state.

## 5. Accessibility

Every control has a label (rows: "Copy password for <title>", the menu: "More actions for <title>"); identifiers for
tests: `menubar.search`, `menubar.row.<i>`, `menubar.copyPassword.<i>`, `menubar.more.<i>`, `menubar.copyUsername`,
`menubar.copyPassword`, `menubar.copyCode`, `menubar.openInApp`, `menubar.openWebsite`, `menubar.lock`,
`menubar.open`, `menubar.settings`, `menubar.quit`, `menubar.unlock`, `menubar.unlockBiometric`, `menubar.locked`,
`menubar.empty`, `menubar.generator`, `menubar.generator.back`, `menubar.feedback`, `menubar.unavailable`. Text uses text styles (Dynamic Type safe); a solid surface and the
`Theme` text colours, because macOS blends text on its see-through panel until it looks rough (so Reduce Transparency needs nothing); every action has a menu or keyboard path.

## 6. Tests

- `MenuBarModelTests` (28): states, summaries only, no retained secret, copy through the fake clipboard and its 30 s
  clear, lock and auto-lock clear everything, 30 s idle clear, Open in UrKey slot, URL schemes, locked popover and
  biometrics, settings persisted, shortcut register/unregister through a fake registrar (no real hotkey), taken
  shortcut, login item failure.
- `scripts/apple.sh shots mac` renders the popover unlocked and locked, light and dark (offscreen, test data).
- `MenuBarUITests` drives the status item with XCUITest and skips with a recorded reason if the accessibility API
  cannot reach it.

## 7. Decisions and deviations

- `MenuBarExtra` kept as proposed. Its only gap, opening it from code, is bridged by clicking the status item button.
- The global shortcut is not tested by pressing keys; the registration paths are tested with a protocol fake and the
  Carbon calls are checked by the app build.
- Only logins are listed (notes and SSH keys have nothing to copy here).
- Menu bar settings are in the Settings window, which is empty while locked, so they cannot be changed from the lock
  screen (as all other settings).
- 2026-12-26 (owner: "make it cleaner"): pictures and one main button instead of a grey symbol, a slim bottom bar instead
  of the menu list, a highlight under the pointer, and a panel as tall as its rows (no scroll view; at most 8 rows).
- 2026-12-30 (owner: "it shows a lot"): 3 recent logins instead of 8 with the favourites first; copy buttons in the row instead of in the ⋯ menu.
