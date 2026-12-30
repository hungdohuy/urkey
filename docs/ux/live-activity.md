# Copy countdown Live Activity (iPhone)

Status: built 2026-11-28 (owner request). Related: [`native-ui-refresh.md`](native-ui-refresh.md),
[`../architecture/ios-app.md`](../architecture/ios-app.md), R-ITEM-7 (clipboard clears after 30 s).

## 1. Behaviour

- **Starts** when the iPhone app copies a secret: the copy buttons of the item detail (password and other
  hidden fields), the one-time code, and the generator. It goes through `AppModel.copySecret`, the same path as the
  "copied, clears in 30 s" message on the copied field, so the countdown and the message always agree.
- **Shows** (Dynamic Island, iPhone 14 Pro and later): compact leading is the copy icon (Lucide, `ui-language.md`) in the brand accent,
  compact trailing is the seconds left (monospaced digits), minimal is a ring. Expanded: "Password copied",
  "Clears in 0:29", a thin ring and a **Clear now** button. The lock-screen banner has the same content. The numbers
  are `Text(timerInterval:)` and `ProgressView(timerInterval:)`, so they count down without any update from the app.
  Other iPhones get the lock-screen banner only.
- **Ends** when the clipboard service finishes (cleared at 30 s, or left alone because another app copied since),
  on **Clear now**, when the vault locks, on sign-out, removal or revocation, and at app launch (an activity never
  outlives its copy). A new copy updates the running activity instead of stacking a second one.
- **Clear now** is an App Intent (`LiveActivityIntent`), so it runs in the app process. It calls
  `AppModel.clearCopiedNow()`: `ClipboardService.clearIfOwned()` (only if the clipboard still holds our copy, the
  existing rule) and ends the activity.
- If the app is suspended before 30 s, the activity goes stale (the views then say "Clipboard cleared") and the app ends
  it when it returns to the foreground. The pasteboard itself expires on its own (`UIPasteboardAdapter`, 30 s). The app also
  asks for a short background task while a countdown runs so the end usually happens on time.
- Live Activities off in Settings, or unsupported: nothing is shown and nothing fails; the lit field (design-principles §3.5) is the baseline feedback.

## 2. Privacy rules

- The activity carries only the **kind** of copy (`password`, `oneTimeCode`, `other`), a start date and an end date
  (`CopyCountdownAttributes`). Never a value, an item title, a site, a username or an account. A hosted test checks the encoded state has exactly
  those three keys.
- Text is generic: "Password copied", "One-time code copied", "Copied".
- The lock screen shows it with the phone locked, which is why nothing identifying may ever be added.

## 3. What is where

| Piece | Location |
|-------|----------|
| `CopyCountdownPresenting` (protocol), `NoCopyCountdown`, `CopiedKind` | `UrkeyKit/Sources/UrkeyAppModel/CopyCountdown.swift` (platform-neutral) |
| `ClipboardService.clearDelay`, `onFinished` | `UrkeyKit/Sources/UrkeyKit/Clipboard/ClipboardService.swift` |
| ActivityKit presenter, launch cleanup, bridge wiring | `Urkey/iOS/CopyCountdownPresenter.swift` (iOS app only) |
| Attributes, `ClearCopiedIntent`, `CopyCountdownBridge` | `LiveActivityShared/CopyCountdownShared.swift` (compiled into the app and the extension, `#if os(iOS)`) |
| Extension `UrkeyLiveActivity` (`dev.urkey.app.liveactivity`) | `UrkeyLiveActivity/`, `Config/UrkeyLiveActivity-Info.plist` |

The extension links SwiftUI, WidgetKit, ActivityKit and AppIntents only: no UrkeyKit, no Rust, no keychain or app
group, no entitlements. The app declares `NSSupportsLiveActivities`. The macOS build does not include the extension
(the target dependency and embed step are iOS-only) and the shared files are guarded with `#if os(iOS)`.

## 4. Tests and verification

- Model tests with a fake presenter (`CopyCountdownTests`): start with the 30 s receipt, replaced by a second copy,
  ended on clear, foreign copy, Clear now (only-if-unchanged), lock and sign-out.
- App-hosted tests (`LiveActivityHostedTests`): extension embedded as a WidgetKit extension with no vault settings,
  `NSSupportsLiveActivities`, state keys, generic headlines, intent calls the bridge.
- Simulator screenshots (iPhone 17, test data only): `target/ui-shots/ios/live-activity-{in-app,compact,lockscreen}.png`.
  The expanded island could not be captured: the simulator screenshot does not show the expanded state after a
  long press. Check it on a device (manual-test §8).
- First use shows the system prompt "Allow Live Activities from UrKey?".
