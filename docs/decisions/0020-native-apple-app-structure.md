# 0020. Native Apple app structure: one SwiftUI multiplatform project

- Status: **Accepted** (owner approved 2026-11-27, O-16)
- Date: 2026-11-27
- Requirements: R-MAC-1, R-IOS-1, R-REL-1, R-REL-2, R-REL-3
- Supersedes in part: the `apps/macos` placeholder named in `CLAUDE.md` and overview §3

## Context
V1.1 adds a macOS app and an iOS app with an AutoFill extension. They share almost all screens
and all core logic. The project must build in CI without the owner's Apple account and must not
pull in third-party SDKs.

## Decision
- **Location**: `apps/apple/` replaces the reserved `apps/macos/` (which was never created).
  - `apps/apple/UrkeyCore/` — Swift package: the generated UniFFI bindings plus the
    `UrkeyCore.xcframework` (ADR 0019).
  - `apps/apple/UrkeyKit/` — Swift package: platform services shared by app and extension —
    Keychain store, file-backed encrypted cache, HTTP client, sync loop, auto-lock timer, view
    models. Unit-tested with `swift test` / `xcodebuild test`.
  - `apps/apple/Urkey.xcodeproj` — one multiplatform SwiftUI app target (macOS + iOS) and the
    iOS AutoFill extension target (ADR 0022). Generated from a checked-in spec only if the
    project file becomes a merge problem; until then the `.xcodeproj` is committed.
- **UI**: SwiftUI only, following `docs/ux/` (tokens mapped to a Swift `Theme`). Original design;
  no third-party UI kits. `NavigationSplitView` on macOS and iPad, stacks on iPhone.
- **Minimum OS**: macOS 26 and iOS 26 (one major version behind current). Owner may lower it.
- **Swift**: Swift 6 language mode with strict concurrency; the `Core` handle is used from one
  actor (`CoreActor`) so the Rust object is never touched from two threads.
- **Storage**: the vault cache and sync state are the same encrypted bytes the CLI keeps
  (ciphertext + sync JSON from `Core::export_sync`), in a file inside the App Group container so
  the extension can read it. Secrets are in the Keychain only (ADR 0021).
- **Dependencies**: no third-party Swift packages. Apple frameworks only (SwiftUI, Security,
  LocalAuthentication, AuthenticationServices, Network).
- **CI**: the macOS job builds the xcframework and runs `xcodebuild test` for macOS and the iOS
  simulator with ad-hoc signing ("Sign to Run Locally"). Release signing, entitlements that
  need a team id (App Groups, Keychain sharing, AutoFill), notarization and TestFlight are
  owner steps (R-REL-2) and are never committed as secrets.

## Alternatives considered
- Separate macOS (AppKit) and iOS (UIKit) apps: more code, no benefit for this UI.
- Catalyst: weaker macOS feel and still needs the iOS extension separately.
- Cross-platform UI (Flutter, React Native, Tauri): adds a runtime and third-party code next to
  secrets; rejected (R-REL-3).

## Consequences
- Developers need full Xcode (not only the Command Line Tools) to build the apps.
- Entitlement-dependent features (App Group sharing with the extension, Keychain access group,
  AutoFill) cannot be tested end to end until the owner provides a team id; unit tests and the
  simulator cover the rest.
- `CLAUDE.md`'s repository layout and overview §3 change from `apps/macos` to `apps/apple` once
  this ADR is accepted.
