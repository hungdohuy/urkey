# Native UI refresh: Liquid Glass, iOS tab bar, macOS 26 conventions

Status: **Approved by default (Q-U1..Q-U11 defaults); U1 to U9 built 2026-11-28.** Owner checks on real devices remain (§10, "Only a Mac or device can verify").
Owner request: "improve the UI on the app using the system design (Apple HIG) for mobile and Mac
app, having a bottom tab bar for the iOS app, with Liquid Glass".
Related: [`design-principles.md`](design-principles.md), [`brand.md`](brand.md),
[`screens.md`](screens.md), [`../architecture/ios-app.md`](../architecture/ios-app.md) §5,
[`../architecture/native-apps.md`](../architecture/native-apps.md),
[`live-activity.md`](live-activity.md) (the iPhone copy countdown).

**Icons and words since 2026-12-28:** the owner chose Lucide icons everywhere, so the SF Symbol names, button labels and dialog
texts below are history; [`ui-language.md`](ui-language.md) holds the current ones. Only Face ID, Touch ID and the icons the system
draws itself are still Apple's. Layout, materials and accessibility rules here still apply.

**HIG source.** The owner chose the Apple design skill `dickwu/apple-design-skill` (MIT), whose
`references/hig/*.md` pages are Apple's HIG text. Citations below use its format,
`file.md › Heading`. The skill was used as reference data only. Its five review lenses (accessibility,
platform conventions, visual craft, interaction, content) set the order of §2 and §3.

**Targets and SDK.** Deployment target iOS 26.0 / macOS 26.0 (`Config/Base.xcconfig:5-6`,
`UrkeyKit/Package.swift:11`). The installed SDKs are iOS 27.1 / macOS 27, so the compiler accepts
newer APIs that would crash on a 26.0 device. Every API named here was checked in the installed
`SwiftUI`/`SwiftUICore` `.swiftinterface` files and is available at 26.0 unless marked
otherwise. No API newer than 26.0 is used without `if #available`.

## 1. Scope and constraints

- Change only the presentation layer: `apps/apple/Shared`, `apps/apple/Urkey`,
  `apps/apple/Urkey/iOS`, `apps/apple/UrkeyAutoFill`, the UI tests, plus one small model addition
  (`SearchModel`, §5.3). No change to `client-core`, crypto, sync or storage.
- Security rules carry over unchanged (§9). The UI name is always **UrKey**.
- The look comes from system components. Brand identity lives in the accent colour, the mark on
  the lock and onboarding screens, and item-type tints (`branding.md › Best practices`: "Express
  your brand with familiar components").

## 2. HIG audit of the current UI (from code, unverified on screen)

Done in the style of `code-audit.md`: search the code, read the matches, cite `path:line`. Paths
are relative to `apps/apple/`. Contrast was computed from the hex values in `Shared/Theme.swift`
and `Shared/ItemPresentation.swift` (WCAG formula).

**Critical**

| # | What | Where | HIG |
|---|------|-------|-----|
| A1 | Item-type tiles draw a **white glyph on the dark-mode tints**: 1.99:1 on login `#2CC5FF`, 1.78:1 on note `#F2B94B`, 2.29:1 on SSH `#B89BFF`, 2.83:1 on unknown `#8D99BE`. These are below 3:1 for meaningful icons. Light mode passes (4.47 to 6.79:1). | `Shared/ItemPresentation.swift:52-54` | `accessibility.md › Vision` ("Strive to meet color contrast minimum standards"). Fix: navy glyph `#03122E` in dark mode, 6.58 to 10.46:1 (§6.2) |
| A2 | Fixed widths and heights that break at large Dynamic Type sizes: generator length label `frame(width: 90)`, TOTP bar `frame(width: 60)`, the conflict list height `count * 64 + 8`, and fixed symbol sizes. | `Urkey/ItemEditorView.swift:161`, `Urkey/ItemDetailView.swift:209`, `Urkey/AttentionViews.swift:30`, `Urkey/VaultView.swift:259`, `Urkey/iOS/SettingsList.swift:28`, `Urkey/RevokedView.swift:16` | `typography.md › Supporting Dynamic Type` ("Make sure your app's layout adapts to all font sizes") |

**High**

| # | What | Where | HIG |
|---|------|-------|-----|
| A3 | iOS has no tab bar. Top-level areas sit in a `NavigationSplitView` sidebar plus a Settings sheet, so on iPhone, Settings and categories are one level back from the list. | `Urkey/iOS/IOSVaultView.swift:16-41` | `tab-bars.md › Tablet (iPadOS)` ("Prefer a tab bar for navigation"), `sidebars.md › Mobile` ("Consider using a tab bar first") |
| A4 | Opaque custom backgrounds behind the system chrome: `Theme.surface0` fills the whole root behind the split view, the Settings window, the AutoFill sheet, and the SSH prompt. They replace the material and its scroll edge effect. | `Urkey/RootView.swift:25`, `Urkey/SettingsView.swift:34`, `UrkeyAutoFill/CredentialProviderViewController.swift:122`, `Urkey/SSHPrompt.swift:145` | `liquid-glass.md › Review checklist` item 6, `toolbars.md › Best practices` ("Reduce the use of toolbar backgrounds") |
| A5 | iPhone **New** is a hand-built opaque accent circle with a drop shadow, floating over the list. | `Urkey/iOS/IOSVaultView.swift:151-163` | `code-audit.md › Liquid Glass in code` (hand-built bar or overlay), `toolbars.md › Actions` |
| A6 | **Decrypted content in a navigation title**: a tag filter makes the tag name the list's title. On iPad that title can appear as the scene title in the app switcher and window menus. | `Urkey/iOS/IOSVaultView.swift:115,175` | Security rule (§9). Also `toolbars.md › Titles` |
| A7 | macOS window is titled with the app name. | `Urkey/UrkeyApp.swift:12`, `Urkey/iOS/IOSVaultView.swift:80` | `toolbars.md › Titles` ("Don't title windows with your app name") |

**Medium**

| # | What | Where | HIG |
|---|------|-------|-----|
| A8 | App-specific Appearance picker (System, Light, Dark). | `Urkey/SettingsView.swift:84`, `Urkey/UrkeyApp.swift:15` | `dark-mode.md` ("Avoid offering an app-specific appearance setting") |
| A9 | Cards drawn by hand (`surface1`/`surface2` with a border) around detail rows, conflict columns and kit keys. On iOS 26 grouped `Form` sections do this natively. | `Urkey/ItemDetailView.swift:183`, `Urkey/AttentionViews.swift:133`, `Urkey/EmergencyKitView.swift:101` | `lists-and-tables.md › Style`, `layout.md › Visual hierarchy` |
| A10 | Custom primary button (`PrimaryButtonStyle`, a rounded rectangle) next to system `.borderedProminent` buttons. The app ends up with two primary looks. | `Shared/Theme.swift:107-119` vs `Urkey/ItemEditorView.swift:60` | `buttons.md › Style`, `toolbars.md › Actions` ("Use the .prominent style for key actions") |
| A11 | Editor Save and Cancel sit at the bottom of a scroll view, not in the toolbar. | `Urkey/ItemEditorView.swift:54-64` | `toolbars.md › Item groupings` ("Group … critical actions like Done, Close, or Save in dedicated … sections") |
| A12 | On the Mac, Settings sits at the bottom of the sidebar. It duplicates the app menu item. | `Urkey/VaultView.swift:102-114` | `sidebars.md › Desktop` ("Avoid putting critical information or actions at the bottom"), `settings.md › Desktop` |
| A13 | Banners show state by colour and text only, with no symbol. | `Shared/Theme.swift:123-155` | `color.md › Inclusive color` |
| A14 | Toast disappears after 3 s and only carries an identifier, with no VoiceOver announcement. | `Urkey/Toast.swift:13,24-38` | `accessibility.md › Cognitive` ("Minimize use of time-boxed interface elements") |

**Low.** The brand mark repeats (Mac sidebar header, AutoFill header with mark and wordmark at
`UrkeyAutoFill/AutoFillView.swift:48-49`): `branding.md › Best practices` ("Resist the temptation
to display your logo throughout"). `textFieldStyle(.roundedBorder)` is used on most fields
(`Urkey/OnboardingViews.swift:63-168`, `Urkey/LockView.swift:21,44`). Inside `Form` these fields
should drop the bezel.

**What works, and stays.** Masking with fixed 8 dots, reveal with auto-hide, copy toasts that never
contain the value, `touchTarget()` 44 pt on iOS (`Shared/Theme.swift:178-185`), labelled icon
buttons, swipe actions, `NavigationSplitView` on the Mac, system `searchable`, the privacy cover
window, and `secretEntry()`. Light-mode text tokens pass: text-3 is 5.05:1 on surface-0, accent is
5.98:1 on white.

## 3. Principles for the refresh

1. **Glass is chrome, never content** (`liquid-glass.md › The two layers`). Tab bars, toolbars,
   sidebars, sheets, menus and popovers get Liquid Glass from the system. Lists, forms, item
   fields, banners and empty states stay on the content layer: system grouped backgrounds or
   standard materials. No custom `glassEffect` (the toast that had one is gone, §6.5).
2. **No glass on glass, no paint under bars.** Nothing custom goes in a toolbar item's background
   or under a bar. No `toolbarBackground(_:for:)` with a colour, and no full-bleed `Theme.surface*`
   behind a `NavigationSplitView`, `TabView` or sheet (A4). Scroll edge effects stay `.automatic`.
3. **Colour budget** (`liquid-glass.md › Color on glass`, `branding.md › Best practices`). The
   accent is set once at the root with `.tint(Theme.accent)`. It colours the selected tab, the one
   prominent action per view, links and status. At most one `.borderedProminent` or
   `.glassProminent` per view. Toolbar symbols stay monochrome. The brand gradient appears only in
   the lock and onboarding header behind the mark (brand.md §4).
4. **Semantic text styles and colours.** Use `.primary`, `.secondary` and `.tertiary` foreground
   styles instead of `Theme.text1/2/3` for text that can sit on materials, so vibrancy and Increase
   Contrast apply (`materials.md › Standard materials`, `color.md › System colors`). Keep
   `Theme.ok/warn/danger` for state, always next to a symbol and words.
5. **Dynamic Type everywhere.** Use only text styles (`.body` is 17 pt on iOS, 13 pt on macOS). Use
   `@ScaledMetric` for tile and icon sizes, and no fixed text widths. At accessibility sizes, rows
   switch from `HStack` to `VStack` through `ViewThatFits` or `dynamicTypeSize.isAccessibilitySize`
   (`typography.md › Supporting Dynamic Type`).
6. **Accessibility states have an answer** (`liquid-glass.md › Review checklist` item 5). System
   glass handles Reduce Transparency and Increase Contrast itself. The one custom glass element (the
   toast) reads `@Environment(\.accessibilityReduceTransparency)` and becomes an opaque capsule.
   Motion respects `accessibilityReduceMotion`. Targets are at least 44×44 pt on iOS and 28×28 pt on
   macOS (`accessibility.md › Mobility`).
7. **Light and dark follow the system** (`dark-mode.md`). See Q-U4 about removing the picker.
8. **Titles carry only fixed strings.** `navigationTitle`, `navigationSubtitle`, window titles and
   scene titles never contain item titles, tag names or any other decrypted text (A6).

## 4. Glass recipes (all 26.0 APIs, from the SDK)

| Need | API | Use |
|------|-----|-----|
| Floating custom element | `glassEffect(_ glass: Glass = .regular, in shape:)`; `Glass.regular`, `.clear`, `.identity`, `.tint(_:)`, `.interactive(_:)` | toast only: `.glassEffect(.regular, in: .capsule)`; never `.clear` (no rich media behind) |
| Group of glass shapes | `GlassEffectContainer`, `glassEffectID(_:in:)`, `glassEffectUnion`, `glassEffectTransition` | not needed now; required if more than one custom glass shape ever shares a screen |
| Glass buttons | `.buttonStyle(.glass)`, `.buttonStyle(.glassProminent)` | only for a control floating over content outside a bar (none planned, see Q-U3) |
| Form buttons | `.buttonStyle(.borderedProminent)` / `.bordered`, `.controlSize(.large)`, `buttonSizing(.flexible)` | primary and secondary actions in forms |
| Toolbar grouping | `ToolbarSpacer(_ sizing: SpacerSizing = .flexible, placement:)` with `.fixed`/`.flexible`; `ToolbarContent.sharedBackgroundVisibility(_:)` | split toolbar items into at most three glass groups (`toolbars.md › Item groupings`) |
| System toolbar items | `DefaultToolbarItem(kind: .search / .sidebarToggle / .title, placement:)` | positions the search field explicitly where needed |
| Tab bar | `TabView(selection:)` + `Tab(_:systemImage:value:content:)`, `Tab(value:role:content:)`, `TabRole.search`, `.tabViewStyle(.sidebarAdaptable)`, `.tabBarMinimizeBehavior(.onScrollDown)`, `.tabViewSearchActivation(.searchTabSelection)`, `.badge(_:)`, `tabViewSidebarHeader` | §5 |
| Bottom accessory | `tabViewBottomAccessory(content:)` (26.0); `tabViewBottomAccessory(isEnabled:content:)` is **26.1**: needs `#available` | not used (Q-U10) |
| Search | `searchable(text:placement:prompt:)`, `searchToolbarBehavior(.minimize)` (iOS only), `searchFocused(_:)` | Search tab, Mac toolbar search |
| Bars next to scrolling content | `safeAreaBar(edge:alignment:spacing:content:)`, `scrollEdgeEffectStyle(_:for:)` (`.automatic/.soft/.hard`), `scrollEdgeEffectHidden` | Mac sidebar sync footer; leave styles automatic |
| Content under a sidebar | `backgroundExtensionEffect()` | only for an image hero; none planned |
| Mac window | `.containerBackground(_:for: .window)`, `.windowToolbarStyle(_:)`, `toolbar(removing:)`, `.navigationSubtitle(_:)`, `inspector(isPresented:content:)` | §7 |
| Titles | `toolbarTitleMenu(content:)` (iOS 16+), `navigationSubtitle` (iOS 26) | category picker in the Vault tab title |

## 5. iOS and iPadOS information architecture

### 5.1 Tabs

The tab bar holds three sections plus search (`tab-bars.md › Best practices`: "Use the
appropriate number of tabs … easier to navigate among fewer tabs"; "Use a tab bar to support
navigation, not to provide actions").

| Tab (`AppTab` value) | Icon | Content | Why |
|---|---|---|---|
| **Vault** (`.vault`, default) | `AppIcon.login` | item list → item → editor; Lock, New, Sort, category title menu | the main job: find and copy |
| **Generator** (`.generator`) | `AppIcon.generate` | standalone generator: copy, make another, options | a frequent standalone task. Today it only exists inside the editor |
| **Settings** (`.settings`) | `AppIcon.settings` | today's `SettingsList` pages: General, Security, AutoFill, Devices, Activity, About | settings were a sheet, which is modal and kept the vault from being reached |
| **Search** (role `.search`) | system | global search over every item, ignoring the category | `search-fields.md › Search as a tab`, "button appearance" |

- **Needs attention is not a tab.** A tab that is empty most of the time breaks "Don't disable or
  hide tab bar buttons". Conflicts show as `.badge(vault.conflicts.count)` on the Vault tab
  ("Use a badge to indicate that critical information is available": unsynced work is critical,
  design-principles §2.8), plus a "Needs attention (n)" row at the top of the list that opens
  `AttentionView`. Password-health checks in the style of other managers are a new feature
  (Q-U2).
- Lock is an **action**, so it is a toolbar button in the Vault tab, not a tab.
- Labels are single words. Icons are Lucide outlines (`ui-language.md` §1).
- `.tabBarMinimizeBehavior(.onScrollDown)` on iPhone. Tapping a tab or scrolling to the top
  restores the bar (`tab-bars.md › Phone`).
- The tab selection is `@State` inside the unlocked view. A lock destroys it, so every unlock
  opens on Vault.

```swift
TabView(selection: $tab) {
    Tab("Vault", image: AppIcon.login.asset, value: AppTab.vault) { VaultTab(vault: vault) }
        .badge(vault.conflicts.count)
    Tab("Generator", image: AppIcon.generate.asset, value: AppTab.generator) { GeneratorTab(vault: vault) }
    Tab("Settings", image: AppIcon.settings.asset, value: AppTab.settings) { SettingsList() }
    Tab(value: AppTab.search, role: .search) { SearchTab(vault: vault) }
}
.tabViewStyle(.sidebarAdaptable)
.tabBarMinimizeBehavior(.onScrollDown)
.tabViewSearchActivation(.searchTabSelection)
.accessibilityIdentifier("tabs.root")
```

### 5.2 Vault tab

- On iPhone and iPad, a `NavigationSplitView` with two columns, list and item. The categories
  sidebar column goes away. Categories move into **`toolbarTitleMenu`** on the list title: All
  Items, Favorites, Logins, Secure Notes, SSH Keys, then Tags as a submenu. The title is the fixed
  category name, or "Tagged" for any tag (A6). The chosen tag shows inside the list as a removable
  filter chip row.
- The `navigationSubtitle` carries the sync state ("Synced", "Offline · 2 changes waiting"). It is
  fixed text from `SyncUIState.message`, never vault data. The `SyncIndicator` (`sync.indicator`)
  stays as the list's header row for VoiceOver and tests.
- Toolbar on the list: leading **Lock** (`toolbar.lock`, `lock.fill`, ⌘L). Trailing group: **New**
  menu (`toolbar.new`: Login ⌘N, Secure Note, SSH Key), then `ToolbarSpacer(.fixed)`, then
  **Sort** (`toolbar.sort`). The floating button goes away (A5, Q-U3). The **Settings** gear
  (`toolbar.settings`) is removed because Settings is a tab now.
- Rows: `List` with `.listStyle(.insetGrouped)`. Swipe actions stay as today: trailing Delete
  (destructive, confirmed) and Edit. Add a leading swipe **Favorite** (`star`). The context menu
  stays.
- Item and editor push in the detail column as today (`\.popToList` keeps working). The one open
  item rule stays: `VaultModel` holds at most one decrypted `ItemDetailModel`.
- Empty state: `ContentUnavailableView("Add your first login", systemImage: "key", description:
  …)` with a **New Login** button. The identifier `list.empty` stays on the title.

### 5.3 Search tab

- A `NavigationStack` with a results `List` and `.searchable(text:prompt: "Search all items")`.
  With `.searchTabSelection` the field focuses at once, the "button appearance" style
  (`search-fields.md › Search as a tab`: "Choose the button appearance to help people quickly find
  what they need").
- **Model change:** a new `SearchModel` (UrkeyAppModel) has its own `query` and `matching` set,
  built on `VaultData.search`, and reads `vault.items`. Today `VaultModel.query` would filter the
  Vault tab as well. Opening a result calls `vault.select(id)`. Leaving the tab closes it
  (`vault.closeDetail()`), so only one decrypted item exists across tabs. Unit tests in
  `UrkeyAppModelTests`: the query is independent of `filter`, results are empty after lock, and
  switching tabs closes the item.
- No recent-search history (it would persist plaintext queries). Suggestions are not offered.
- The Vault tab loses its pinned search field on iPhone. On iPad and Mac, search stays in the
  toolbar (`search-fields.md › Tablet and desktop`).

### 5.4 Generator tab

`Form` (grouped) with sections: the value in a monospaced, selectable text (`generator.value`),
strength, the kind picker (`generator.kind`, segmented), options (length `Slider` with a
`LabeledContent` label, no fixed width), and actions: **Copy** (`generator.copy`, the one
`.borderedProminent`) and **Regenerate**. (2026-12-30: a page of cards instead of a form, the value lights up when copied; see "Changed 2026-12-30".) The value is not kept
when the tab is left or the app locks. The editor still opens the same `GeneratorView` as a sheet
with **Use**.

### 5.5 Settings tab

`SettingsList` without its own `NavigationStack` sheet wrapper and without **Done**
(`settings.done` goes away). Rows push the same pages. Pages use `Form` with `.formStyle(.grouped)`.
The locked branch stays as a safety net, though it is unreachable because a lock replaces the
whole tab view.

### 5.6 Lock, privacy cover, sheets

- `RootView` keeps its phase switch. `.unlocked` shows the tab view, every other phase shows its
  full screen. Locking tears down the tab view, its navigation stacks, the generator value and the
  search query. This is the existing teardown: no decrypted state survives in view state.
- `PrivacyCover` stays a separate window above everything, tab bar included. Its background
  becomes `Color(.systemBackground)` with the mark (still opaque: Reduce Transparency is not a
  concern there).
- Sheets (attention, SSH import, prompts) use the system sheet with its glass at partial detents.
  Do not use `presentationBackground` with a colour. One sheet at a time (`sheets.md › Best
  practices`). Attention gets `.presentationDetents([.medium, .large])` and a grabber.
- **iPadOS menu bar.** Add `.commands { CommandMenu("Vault") { Lock ⌘L; New Login ⌘N } }` to the
  iOS `WindowGroup`, so the shortcuts work from every tab, not only when the toolbar button is on
  screen.

### 5.7 iPad

`.sidebarAdaptable` shows a sidebar (or a top tab bar the user can switch to) with Vault,
Generator, Settings and Search (`tab-bars.md › Tablet (iPadOS)`). `tabViewSidebarHeader` shows
nothing brand-related (Low audit item). The Vault tab's split view shows list and item side by
side. Layout decisions use `horizontalSizeClass`, never the device idiom
(`layout.md › Size classes`). Categories as `TabSection` sidebar entries are an option (Q-U6).

### 5.8 AutoFill sheet

`AutoFillView` moves into a `NavigationStack`: title "Choose a Login" (fixed text), the requested
host as `navigationSubtitle` (host from the system request, not from the vault). **Cancel** goes in
`ToolbarItem(placement: .cancellationAction)` (`autofill.cancel`). The brand header (mark and
wordmark) is removed. "Show all logins" uses `.searchable` instead of a bordered `TextField`
(`autofill.search` moves to a container, since no UI test drives it). The unlock form becomes a
grouped `Form`. **Unlock with Face ID** is the single `.borderedProminent` when offered; otherwise
**Unlock**. Rows go in an `.insetGrouped` list. The opaque `background(Theme.surface0)` at
`CredentialProviderViewController.swift:122` is removed (A4).

## 6. Shared components (both platforms)

### 6.1 Theme (`Shared/Theme.swift`)
- Keep the tokens (web parity, brand.md §3) but stop using surfaces as full-screen fills. Add
  `Theme.typeGlyph = Color.adaptive(light: 0xFFFFFF, dark: 0x03122E)`.
- Replace `PrimaryButtonStyle` with `View.primaryAction()`: `.buttonStyle(.borderedProminent)
  .controlSize(.large).buttonSizing(.flexible)`. The tint comes from the root.
- Root: `.tint(Theme.accent)` on `RootView`. Add an `AccentColor` asset with the same light and dark
  values, so system controls outside SwiftUI tint match.

### 6.2 Item rows and type tiles
`TypeTile`: `@ScaledMetric(relativeTo: .body) var size = 32`, glyph in `Theme.typeGlyph` (A1:
≥ 6.58:1 in dark mode, ≥ 4.47:1 in light), `RoundedRectangle(cornerRadius: size * 0.28, style:
.continuous)`. `ItemRow`: title `.body`, subtitle `.subheadline` + `.secondary`. The status symbols
keep their accessibility labels. The pending dot gets an SF Symbol (`icloud.slash`) so colour is not
the only cue.

### 6.3 Detail and editor
- **Detail:** `Form { Section("Username") … }.formStyle(.grouped)` replaces the hand-drawn cards
  (A9). The header (tile, title in `.title2`, type) is the first section without a background. The
  item title is **never** the `navigationTitle` (§3.8). Every button inside a row gets
  `.buttonStyle(.borderless)`. Otherwise a tap on the row fires the first button: a known `List`
  behaviour, and a real risk for Reveal next to Copy. Edit goes to the toolbar (`detail.edit`,
  trailing). More is a toolbar `Menu` (`detail.more`, `ellipsis`) holding Delete.
- **Editor:** a grouped `Form`. Fields drop `.roundedBorder`. Save goes in
  `ToolbarItem(placement: .confirmationAction)` (`editor.save`, ⌘Return, prominent by the system)
  and Cancel in `.cancellationAction` (`editor.cancel`, Esc) (A11, `toolbars.md › Actions`). The
  generator stays a popover on iPad and Mac and a sheet on iPhone (`adaptiveSheet()`).
- TOTP: the progress becomes a small `Gauge(value:in:)` with `.gaugeStyle(.accessoryCircularCapacity)`.
  No fixed width (A2). It turns amber in the last 5 s and announces nothing on each tick.

### 6.4 Banners
`Banner` gets a leading symbol per kind (`exclamationmark.octagon.fill`, `exclamationmark.triangle.fill`,
`checkmark.circle.fill`) and the same tinted fills. It stays on the content layer, not glass (A13).

### 6.5 Toast (removed 2026-12-30)
**Removed on Mac and iPhone:** the copied field lights up instead (design-principles §3.5). The text below is the old design.

The only custom glass. It is a functional overlay, transient, and floats over content.

```swift
Label(message, systemImage: "checkmark.circle.fill")
    .font(.callout.weight(.medium)).foregroundStyle(.primary)
    .padding(.horizontal, Theme.space4).padding(.vertical, Theme.space2)
    .modifier(ToastSurface())   // reduceTransparency ? .background(.regularMaterial, in: .capsule)
                                //                    : .glassEffect(.regular, in: .capsule)
```

- On iOS the toast moves from `RootView` into each tab's content (`.toastHost()` modifier), so it
  sits above the tab bar inside the safe area. On the Mac it stays at the bottom of the window.
- Post `AccessibilityNotification.Announcement(message).post()` (`import Accessibility`). The duration stays 3 s, or 6 s
  while VoiceOver runs (A14, Q-U9). The text still never contains a value.

### 6.6 Lock, onboarding, Emergency Kit, revoked
- **Lock:** a centred column (max width 400) on `Color(.systemBackground)`. The mark sits over a
  soft brand-gradient wash at 15% opacity: the one permitted brand moment (brand.md §4). It is
  content layer, not glass. Order: title, reason, then **Unlock with Face ID** as the single
  prominent button when offered, the password field, **Unlock** (prominent only when no biometric
  is offered), and the Recovery link. All identifiers stay (`lock.*`).
- **Onboarding:** the welcome choices use **Create Account** as the prominent button,
  **Sign In** bordered, and the recovery link. Create, sign-in and recovery forms become grouped
  `Form`s with section footers for the explanations (`onboarding.md › Best practices`: brief, no
  memorising).
- **Emergency Kit:** the two keys in grouped sections, monospaced and selectable, ids unchanged.
  Print and Save in a section, the confirmation field, and **Continue** (prominent, disabled until
  it is valid).
- **Revoked:** the same structure, with the danger symbol at a `@ScaledMetric` size.

## 7. macOS 26

- **Window:** `Window("UrKey", id: "main")` stays (the scene name is "UrKey"), but the
  toolbar title becomes the current category (fixed strings, "Tagged" for tags) through
  `.navigationTitle` on the list column (A7, §3.8). The root `Theme.surface0` fill is removed for the
  unlocked phase (A4), so the sidebar's glass and the window background are the system's.
  Onboarding, lock and revoked phases use `.containerBackground(.background, for: .window)`.
- **Sidebar:** `List(selection:)` with `.listStyle(.sidebar)`, two levels at most
  (`sidebars.md › Best practices`). The header row keeps `vault.title` but loses the mark (Q-U7).
  The gear at the bottom is removed (A12): Settings is in the app menu (⌘,). The sync state moves
  into `.safeAreaBar(edge: .bottom)` on the sidebar list. It is information, not an action, and it
  also shows in the window subtitle via `.navigationSubtitle`.
- **Toolbar:** three groups at most (`toolbars.md › Item groupings`). Leading is system (sidebar
  toggle, title). Trailing: [New menu] `ToolbarSpacer(.fixed)` [Sort, Needs attention]
  `ToolbarSpacer(.fixed)` [Lock], then the search field from `.searchable(placement: .toolbar)` at
  the far trailing edge. Symbols without borders, monochrome.
- **Menu bar:** every toolbar command is also in the menu bar (`toolbars.md › Desktop`): the Vault
  menu gets New Login ⌘N, New Secure Note, New SSH Key, Sort By (submenu), Needs Attention, and
  Lock ⌘L (exists).
- **Detail column:** the item stays in the third column, as in Mail or Notes. It is the primary
  content, so it is not an inspector. `inspector(isPresented:)` is reserved for a future secondary
  panel (item history) and not used now. Editor Save and Cancel were in the window toolbar until 2026-12-28; now
  they are in a bar above the item, which stays while the form scrolls (Q-U11).
  If the Mac UI tests show that toolbar placement in the detail column hides them at narrow widths,
  keep inline buttons on macOS only (risk R7).
- **Settings window:** keep the `Settings` scene with its `TabView`. The tab labels General,
  Security, SSH, Devices, Activity and About stay, because the tests click `toolbars.buttons["SSH"]`
  and `["Security"]`. Remove `.background(Theme.surface0)` (`SettingsView.swift:34`). Keep
  `.frame(width: 560, height: 460)` (a fixed settings window is the macOS convention,
  `settings.md › Desktop`). Pages use `.formStyle(.grouped)`.
- **SSH prompt:** remove `.background(Theme.surface1)` (`SSHPrompt.swift:145`). Its window or
  panel provides the background.

## 8. Verification

### 8.1 Without pixels (every task)
1. `scripts/apple.sh build` and `scripts/apple.sh ios`: compile for macOS and the iOS simulator.
   `scripts/apple.sh lint` (no print/dump/NSLog).
2. `scripts/apple.sh test`: package and model tests, including the new `SearchModel` tests and a
   `ThemeContrastTests` that recomputes the pairs in §2 A1 and §6.2 from the hex values (≥ 4.5:1
   text, ≥ 3:1 glyphs, both appearances).
3. `scripts/apple.sh uitest` (Mac) and `uitest --ios`: identifier assertions (§9.2). Layout is
   checked through `isHittable`, existence and order, never by pixel comparison.
4. Accessibility audit in UI tests: `try app.performAccessibilityAudit()` (Xcode 15+ XCTest) on the
   lock screen, the vault list, the detail, the editor, the generator and Settings, run once at the
   default size and once with launch argument `-UIPreferredContentSizeCategoryName
   UICTContentSizeCategoryAccessibilityXL`.

### 8.2 Screenshots (`scripts/apple.sh shots`, owner-approved kinds only)
Allowed: **iOS simulator screenshots** and **offscreen renders of our own views**, test data
only, written to `target/ui-shots/` (git-ignored). Never desktop or window capture, never
recording. The existing opt-in macOS offscreen renderer `UrkeyTests/ScreenshotTests.swift`
(`URKEY_SCREENSHOT_DIR`) is the basis for the Mac half. The command must cover:

| Screen / state | iOS simulator (iPhone + iPad) | macOS offscreen render |
|---|---|---|
| Lock: password only; biometric offered; error shown | ✓ | ✓ |
| Onboarding: welcome, create form with a problem, Emergency Kit | ✓ | ✓ |
| Vault list: empty; 12 fixture items with tags, favourite, pending, conflict + badge; title menu open | ✓ (tab bar at rest and minimised after scroll) | list column ✓ |
| Item detail: login hidden; login revealed (fixed fake value `test-only-Pa55`); TOTP; SSH key | ✓ | ✓ |
| Editor: new login; edit with validation message; generator popover/sheet | ✓ | ✓ |
| Generator tab: Random and Passphrase | ✓ | ✓ (`GeneratorView`) |
| Search tab: focused empty; results; no results | ✓ | n/a |
| Settings: list, Security (biometric on, vault-only note), AutoFill | ✓ | each Settings tab ✓ |
| Needs attention sheet with one conflict | ✓ | ✓ |
| AutoFill sheet: locked, choosing, no matches | ✓ (`AutoFillView` hosted in the app in test mode) | n/a |
| Toast visible | ✓ | ✓ |

Variants for each row: **light** and **dark**; **Dynamic Type** `accessibility-extra-large`
(simulator: `xcrun simctl ui <udid> content_size accessibility-extra-large`; renders:
`.dynamicTypeSize(.accessibility3)`); **Increase Contrast** (`xcrun simctl ui <udid>
increase_contrast enabled`). **Reduce Transparency**, if feasible: simctl has no switch, so render
the toast and the lock screen offscreen with `.environment(\.accessibilityReduceTransparency, true)`
and note that system glass is not shown in that variant. Files are named
`<platform>/<screen>-<state>-<variant>.png`. Fixture data comes from the UI-test seeding
(`-UrkeyTestMode`), never a real vault.

Limits to state in every review: offscreen renders (`ImageRenderer`) do not draw the system glass
of bars, sidebars or toolbars, so **Mac chrome cannot be reviewed from shots**, only from code and
tests. Simulator shots show glass as the iOS 27 runtime draws it, which may differ from an iOS 26
device (R1).

**Every task U1 to U9 ends with "shots reviewed":** run `scripts/apple.sh shots`, open the
affected rows, and check them against §3 and the §2 lenses (contrast, truncation at AX sizes, one
prominent action, no glass in content, no decrypted text in titles). Note the result in the task's
"done as" line.

## 9. What must not change

### 9.1 Security and privacy behaviour
- Concealed values: 8 fixed dots, explicit Reveal, auto-hide after 30 s, hide on scene change, lock
  and item change. Copy toasts never contain values. The private key reveal is still confirmed.
- No decrypted text in window, scene, navigation or tab titles or subtitles, toasts, or
  accessibility identifiers. Identifiers like `item.<title>` already exist and are test-only
  identifiers inside the process. Do not add new ones that include secrets (no field values).
- The privacy cover covers the app switcher snapshot, sheets and the tab bar. A lock replaces the
  whole unlocked UI. At most one decrypted item model exists at a time.
- `secretEntry()` on master password and Secret Key fields (no system password suggestions). No
  favicons and no remote images. Search queries are not stored.

### 9.2 Accessibility identifiers
Unchanged on both platforms: `welcome.*`, `create.*`, `signin.*`, `recover.*`, `kit.*`, `lock.*`,
`vault.root`, `vault.title` (Mac), `toolbar.lock`, `toolbar.new`, `toolbar.sort`,
`toolbar.attention`, `item.list`, `item.<title>`, `list.empty`, `list.noResults`, `detail.*`,
`editor.*`, `generator.*`, `ssh.*`, `settings.*` (except `settings.done`), `confirm.*`, `prompt.*`,
`attention.*`, `conflict.*`, `toast`, `sync.indicator`, `privacy.cover`, `autofill.*` (except
`autofill.search`, which moves to a container). Menu item titles "Login", "Secure Note",
"SSH Key", "Delete". The Mac Settings tab labels. The `BackButton` lookup.

**Consciously changed (iOS only), with the matching test edits in `UrkeyUITests/iOS/IOSUITests.swift`:**

| Was | Becomes | Test change |
|---|---|---|
| `toolbar.settings` button | Settings tab | new helper `openTab(app, "Settings")`: `app.tabBars.buttons[label]`, falling back to `app.buttons[label]` |
| `settings.done` | gone | `openTab(app, "Vault")` before asserting `toolbar.lock` |
| search field in the Vault list | Search tab | `openTab(app, "Search")`, then `app.searchFields.firstMatch` as today |
| floating New on iPhone | toolbar `toolbar.new` | none (the test already uses `toolbar.new`) |
| `sidebar.*` rows (iOS) | title menu items | not used by tests |
| new | `tabs.root`, `vault.filterMenu`, `generator.tab.root`, `search.results` | new assertions |

A new iOS UI test covers Generator tab → Copy → toast, and the search tab result opening an item,
then switching tabs closing it. Before tapping a tab, tests scroll to the top, because a minimised
tab bar hides labels (R3).

## 10. Work breakdown (each one session; each ends with "shots reviewed", §8.2)

| Task | What | Files | Done when |
|---|---|---|---|
| U1 ✅ | **Foundations:** root tint and AccentColor asset, `primaryAction()`, `Theme.typeGlyph`, `TypeTile` with `@ScaledMetric` and the A1 fix, `Banner` symbols, glass toast with the reduce-transparency fallback and announcement, removal of the full-screen `surface0` fills (A4), `ThemeContrastTests` | `Shared/Theme.swift`, `Shared/ItemPresentation.swift`, `Urkey/Toast.swift`, `Urkey/RootView.swift`, `Assets.xcassets`, `UrkeyTests/` | both platforms build, lint, `apple.sh test`, both uitest suites green, contrast test green, shots reviewed |
| U2 ✅ | **iOS tab shell:** `AppTab`, `UnlockedTabs` (TabView, sidebarAdaptable, minimise, badge), Vault tab with two columns, title menu, toolbar Lock/New/Sort, removal of the floating button and sidebar, Settings as a tab (no Done), `.toastHost()`, iPadOS `CommandMenu`, fixed-string titles (A6) | `Urkey/iOS/IOSVaultView.swift` → `UnlockedTabs.swift` + `VaultTab.swift`, `iOS/SettingsList.swift`, `iOS/UrkeyApp-iOS.swift`, `UrkeyUITests/iOS/IOSUITests.swift` | iOS uitests green with the §9.2 edits on iPhone; manual iPad run of the same tests green; shots reviewed |
| U3 ✅ | **Search tab:** `SearchModel` + tests, `SearchTab`, one-open-item rule across tabs, iOS UI test for search | `UrkeyKit/Sources/UrkeyAppModel/SearchModel.swift`, `Tests/UrkeyAppModelTests/SearchModelTests.swift`, `Urkey/iOS/SearchTab.swift`, `VaultView.swift` (searchable only on Mac and iPad) | model tests and uitests green; shots reviewed |
| U4 ✅ | **Generator tab + generator form:** `GeneratorTab`, `GeneratorView` as a grouped Form without fixed widths (A2), the new uitest | `Urkey/ItemEditorView.swift` (split `GeneratorView.swift`), `Urkey/iOS/GeneratorTab.swift` | uitests green; AX-XL shots show no truncated length label; shots reviewed |
| U5 ✅ | **Detail and editor:** grouped forms, borderless row buttons, toolbar Edit/More/Save/Cancel, TOTP gauge (both platforms) | `Urkey/ItemDetailView.swift`, `Urkey/ItemEditorView.swift`, `UrkeyUITests/*` if the Mac toolbar lookup changes | Mac and iOS uitests green (reveal/hide/copy/edit/delete flows); shots reviewed |
| U6 ✅ | **Lock, onboarding, Emergency Kit, revoked, privacy cover:** forms, the single prominent button, the gradient wash behind the mark only | `Urkey/LockView.swift`, `OnboardingViews.swift`, `EmergencyKitView.swift`, `RevokedView.swift`, `iOS/PrivacyCover.swift` | all create/lock/unlock/biometric uitests green on both platforms; shots reviewed (light, dark, AX-XL) |
| U7 ✅ | **macOS chrome:** titles, sidebar without the gear, `safeAreaBar` sync footer, toolbar groups with `ToolbarSpacer`, Vault menu commands, Settings window and SSH prompt backgrounds | `Urkey/VaultView.swift`, `UrkeyApp.swift`, `SettingsView.swift`, `SSHPrompt.swift` | Mac uitests green (incl. SSH agent and biometric); every toolbar command is in the menu bar; shots reviewed (content only, §8.2 limits) |
| U8 ✅ | **AutoFill sheet:** navigation stack, Cancel in the toolbar, searchable, grouped unlock form, no brand header, opaque background removed | `UrkeyAutoFill/AutoFillView.swift`, `CredentialProviderViewController.swift` | `apple.sh ios` builds and embeds the appex; `AutoFillModelTests` green; shots of the hosted view reviewed; owner device check added to manual §8 |
| U9 ✅ | **Attention, Settings pages, docs:** attention as a detented sheet with a list (no fixed heights), `.formStyle(.grouped)` pages, Appearance picker per Q-U4; update `screens.md`, `design-principles.md` §3, `ios-app.md` §5.1, `PROGRESS.md` | `Urkey/AttentionViews.swift`, `SettingsView.swift`, docs | full `scripts/dev.sh check` + both uitest suites green; shots reviewed for the full §8.2 matrix |

**U1 done as (2026-11-28).** `ThemeHex` (hex pairs) is the single source of the tokens; `Theme.typeGlyph`
(white on light tints, navy `#03122E` on dark tints); `View.primaryAction()` replaces `PrimaryButtonStyle` everywhere;
`.tint(Theme.accent)` on `RootView` and the AutoFill root, `AccentColor.colorset` + `ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME` in
`Base.xcconfig`; `TypeTile` with `@ScaledMetric`; `Banner` with a symbol per kind; the toast is a glass capsule
(`.regularMaterial` capsule under Reduce Transparency), announced with `AccessibilityNotification.Announcement`, 3 s / 6 s with
VoiceOver, hosted by `.toastHost()`; the `surface0/1` fills are gone from the root, Mac Settings, SSH panel and the AutoFill root;
A2 fixes (generator length label stacks at accessibility sizes, TOTP row `ViewThatFits`, Attention list height scales, note editor
`minHeight`, symbols as text styles); Appearance picker, `ThemeChoice` and `preferredColorScheme` removed (the `theme` key is just
ignored). `UrkeyTests/ThemeContrastTests`: 16 pairs, both appearances, 3:1 glyphs and 4.5:1 text, all pass. Not done in U1: the
`Theme.text1/2/3` to `.primary/.secondary` migration outside `ItemRow`/empty states, the privacy cover and lock backgrounds (U6).
**U2 done as.** `Urkey/iOS/UnlockedTabs.swift` (TabView, `.sidebarAdaptable`, `.tabBarMinimizeBehavior(.onScrollDown)`,
`.tabViewSearchActivation(.searchTabSelection)`, badge = conflict count), `VaultTab.swift` (two-column split view, title menu with
fixed titles and "Tagged" for any tag, Lock / New "+" menu / `ToolbarSpacer(.fixed)` / Sort, sync subtitle and header rows, Needs
attention row `toolbar.attention`, detented Attention sheet), `SettingsList` as the Settings tab (no Done), `GeneratorTab` and `SearchTab`
as working stand-ins for U4/U3, `.commands` Vault > Lock. Deviations: (1) Search uses a stateless `VaultModel.searchAll(_:)`
(with a model test) instead of the `SearchModel` of U3; U3 may replace it. (2) The iPadOS menu has Lock only: New Login keeps its
shortcut on the toolbar menu item, because a command from another tab would need a shared tab router. (3) No leading Favorite swipe: the
model has no favourite toggle. (4) `toolbar.attention` is now a list row (iOS). (5) `sidebar.*`, `toolbar.settings` and `settings.done`
are gone on iOS as §9.2 says. A bug found by the tests: the Vault tab's list selection followed items another tab opened and pushed the
detail column; the tab now resets to the list whenever it is left or entered. Only a device can verify: iOS 26.x glass and
tab-bar minimising, iPad sidebar and the title menu on a real iPad.

**U3 done as (2026-11-28).** `UrkeyAppModel/SearchModel` (own `query`, `results`, `refresh()` with overtaken-run guard, `open`, `closeItem`, `discard`), cached per unlocked session by `VaultModel.searchModel()` and cleared by the vault's `discard()` on lock; the stateless `searchAll` is removed. `Urkey/iOS/SearchTab.swift` uses it. `SearchModelTests`: query independent of the Vault filter, blank query, lock clears, one open-item slot (open another result replaces; `closeItem` releases). Deviation: the empty-state text is generic ("Titles, usernames and websites" was dropped from the plan because `data.search` is title-based per the old doc).
**U4 done as.** `Urkey/GeneratorView.swift` (split out of the editor): grouped `Form` (kind picker, value + strength word + `Gauge` + bits + actions, options). Length is `LabeledContent` + `Slider`, no fixed widths. One prominent button: Use in the editor sheet or popover, Copy in the tab. `GeneratorModel.strength` (Weak/Fair/Strong/Excellent from bits, tested) and `clear()`; `GeneratorTab` clears the value when left. Actions come before options so Use stays visible in the Mac popover (fixed 340x520 there). Deviation: the Use button reads "Use This Password" (id unchanged).
**U5 done as.** `ItemDetailView` is a grouped form, one section per field; row actions are `.borderless` and stack under the value at accessibility sizes; Edit and More are toolbar items (`.primaryAction`); `TotpView` uses a circular `Gauge` (hidden from VoiceOver as a static element, amber in the last 5 s). `ItemEditorView` is a grouped form with Save (`.confirmationAction`, ⌘Return) and Cancel (`.cancellationAction`, Esc) in the toolbar; on iOS the back button is hidden (Cancel is the exit). The header block must not use `.combine` (it changed `detail.title`'s label; found by the UI test).
**U6 done as.** `LockView` (scrolling centred column, focus enum, one prominent button: Face ID when offered, else Unlock), `BrandHeader` (mark over a 15% brand-gradient wash, shared by lock, onboarding and the privacy cover), `WelcomeView` (welcome column; form steps are grouped `Form`s with `LabeledContent` rows and footers; Create/Sign In/Recovery forms), `EmergencyKitView` (sections per key, Continue disabled until something is typed), `RevokedView` (scaled symbol, scrolling), `PrivacyCover` on `systemBackground`. Shots reviewed (light only, iPhone): create form, kit, editor, generator sheet and tab, detail, search results, lock. Fixed after review: duplicate "Strength" label in the gauge, stray row separators between buttons. The dark pass hung because a second simulator run overlapped it, so dark, AX-XL and iPad were not reviewed.

**macOS pre-vault forms redone after owner feedback (2026-11-28).** The iOS-style grouped `Form` looked wrong in a wide Mac window (labels left, link-coloured placeholder, no field boxes, brand header in a card). On macOS, welcome step 2 (create, sign in, recovery) now uses `MacColumn` (new, `Shared/Theme.swift`): a scrolling centred column of fixed width (400 pt; 440 pt for the Emergency Kit) with the brand mark and wordmark on the plain window background. Each step is `MacFormPage`: title, a `Form` with `.formStyle(.columns)` of labelled `.roundedBorder` fields (prompts in the standard secondary colour), helper text in secondary caption under the form, a plain `DisclosureGroup("Advanced")` for the server, banners, one prominent default button (Return submits) and a link-style Back. The device field is labelled "Device name" and prefilled with the Mac's name (no "This Mac | Name" row). The first field takes focus on appear. The email prompt uses `Text(verbatim:)`: a literal `name@example.com` was auto-linked and drawn in the link colour (that was the blue placeholder). Emergency Kit on the Mac: selectable key wells, save button, a "Confirm" field and Continue, no grouped sections. The master-password sheets (`PasswordPrompt`, `ConfirmPasswordSheet`, `ChangePasswordSheet`) wrap their fields in `FieldGroup` (columns form on the Mac with visible labels; the same stack as before on iOS). The brand wash padding grew on the Mac so it no longer runs under the title. Lock and revoked were already centred columns and are unchanged. iOS code paths are untouched (`#if os(macOS)` branches). Accessibility identifiers and secret handling are unchanged. Not verifiable offscreen: the exact system field chrome and focus ring, the columns form's label alignment, and Return-to-submit in the real window.

**U7 done as (2026-11-28).** `VaultView`: the content column carries `.navigationTitle(vault.filter.fixedTitle)` and `.navigationSubtitle(syncState.message)` (new `ItemFilter.fixedTitle`, shared with the iOS Vault tab; fixed strings only, "Tagged" for any tag). Sidebar is `.listStyle(.sidebar)`; the "UrKey" text row (`vault.title`, Q-U7) lost the mark; the gear (`sidebar.settings`, removed on purpose, A12) and the divider are gone; the sync state is `.safeAreaBar(edge: .bottom)`. Toolbar: three glass groups with `ToolbarSpacer(.fixed)`: [New] [Sort, Needs attention] [Lock]; the search field is still the list column's `searchable(placement: .toolbar)`, now with `searchFocused`. Menu bar (`VaultCommands` in `UrkeyApp.swift`): File gets New Login ⌘N, New Secure Note ⇧⌘N, New SSH Key ⌥⌘N; Edit gets Find Items ⌘F; the Vault menu has Sort By, Needs Attention, Sync Now ⌘R and Lock ⌘L; Settings ⌘, is the system's. Find and Needs Attention reach the focused window through `focusedSceneValue` (`findItems`, `showAttention`). The commands are named "New Login" etc. so they never match the toolbar menu's "Login" lookups of the UI tests. Settings window unchanged in structure (tab labels kept, fixed 560x460, grouped pages); `Theme.text*` replaced by `.primary`/`.secondary` everywhere (text-3 maps to `.secondary` because `.tertiary` is below 4.5:1). SSH prompt: system `.regularMaterial` under the content, no brand fill. Editor Save/Cancel stay in the toolbar (U5), no inline fallback was needed in the tests.
**U8 done as.** `AutoFillView` is a `NavigationStack` in the system sheet: fixed title ("Unlock UrKey" / "Choose a Login"), the requested host as `navigationSubtitle`, Cancel in `.cancellationAction` (`autofill.cancel`), no brand header, grouped `Form` for the unlock (the Face ID button is the only `.borderedProminent`; **Unlock** is prominent only when no biometric is offered), `.insetGrouped` list for the logins, "Show all logins" as a list row, `.searchable` for the search (`autofill.search` is gone, as §9.2 says; the query is not stored), `hosting.view.backgroundColor = .clear`. All text styles, no fixed sizes. `apple.sh ios` builds and embeds the appex; `AutoFillExtensionHostedTests` pass. The hosted view is not drivable in a UI test (a system-launched extension), so its look is only checked by code and by the owner on a device (manual §8).
**U9 done as.** `AttentionView` is a `NavigationStack` with a principal title (`attention.title`) and **Done** in the toolbar (`attention.done`, Esc). Mac: list beside the comparison, both fill the sheet (no fixed heights). iOS: one grouped `Form` (rows for the conflicts, the comparison below), detented by `VaultTab`; the columns stack under `ViewThatFits` at large text sizes; the hand-drawn `surface1` cards are `.quaternary`. Leftovers of U3-U6 done: `Wordmark` scales with Dynamic Type (`@ScaledMetric`), `SshImportView` is a grouped `Form` with inline Cancel/Import (kept inline so `app.sheets.buttons["ssh.import"]` still finds it), `Theme.text*` migration finished. Appearance picker: already removed (Q-U4). Docs updated: `screens.md` (§2.1, §3.6, §3.12, §3.13, §5), `design-principles.md` (§3.7 native chrome), `brand.md` cross-reference, `PROGRESS.md`.
**Only a Mac or device can verify (U7 to U9).** System glass of the toolbar groups, sidebar and sheets (offscreen renders do not draw it); toolbar overflow at the 520 pt minimum window width (does Needs attention or the search field move into the `>>` menu?); the window title/subtitle look; Find (⌘F) not clashing with the system Find item that `searchable` may add; the SSH panel material over a terminal; the AutoFill sheet on a real iPhone (Face ID button, keyboard, detents); the Attention sheet on an iPhone at accessibility sizes. Shots reviewed for U7 to U9 are in the PROGRESS entry.

U1 comes first (everything builds on it). U2 to U4 are iOS-only and in order. U5 to U8 can follow in
any order. U9 comes last.

## 11. Questions for the owner (default in bold)

- **Q-U1 Tabs.** **Vault, Generator, Settings + Search (role), with Needs attention as a badge and
  list row.** Alternative: drop Generator (it stays reachable from the editor).
- **Q-U2 Password health ("needs attention" in the style of other managers: weak, reused, missing
  2FA).** **Not part of this refresh.** It is a new requirement (`v1.1.md` change, computed in
  `vault-core`, never sent anywhere). If approved later, it becomes a fourth tab, "Security",
  before Settings.
- **Q-U3 Add control on iPhone.** **Toolbar "+" menu (trailing)**, matching iPad and Mac
  (`toolbars.md`). Alternative: a floating `.buttonStyle(.glassProminent)` circle placed with
  `safeAreaBar(edge: .bottom)`. It is easier to reach, but it adds custom glass next to the glass
  tab bar.
- **Q-U4 Appearance picker.** **Remove it from the native apps and follow the system**
  (`dark-mode.md`). The web app keeps its own. Alternative: keep it for parity.
- **Q-U5 iPad start state.** **System default for `.sidebarAdaptable`** (people can switch between
  sidebar and tab bar).
- **Q-U6 Categories on iPad.** **Title menu, the same as iPhone.** Alternative: `TabSection("Vault")`
  in the sidebar with one tab per category, hidden from the compact tab bar with
  `.defaultVisibility(.hidden, for: .tabBar)`. That needs more testing.
- **Q-U7 Mac sidebar header.** **Keep the "UrKey" text row (`vault.title`), drop the mark image**
  (`branding.md`). Alternative: a "Vault" section header with the same identifier.
- **Q-U8 Search tab style.** **Button appearance: the field focuses at once
  (`.searchTabSelection`).** Alternative: a landing page (`.automatic`) with recent items. Recent
  items would add no stored queries.
- **Q-U9 Toast timing.** **3 s, 6 s while VoiceOver runs, plus an announcement.**
- **Q-U10 Bottom accessory.** **Not used.** A sync-state accessory would compete with the tab bar.
  `isEnabled:` needs iOS 26.1.
- **Q-U11 Editor Save/Cancel on Mac.** **Inline since 2026-12-28 (owner):** a bar above the item, where Edit and More are; before
  that the toolbar, as on iOS.

## 12. Risks

| # | Risk | Mitigation |
|---|------|------------|
| R1 | The toolchain is the iOS 27.1 / macOS 27 SDK and the simulator runtime is iOS 27; devices on 26.x may draw glass, tab bar minimising and toolbar groups differently, and the compiler won't flag APIs newer than the 26.0 target unless availability checking catches it. | Only 26.0 APIs (§4); `#available` for 26.1; the owner checks on a 26.x device (manual §8 row added in U9) |
| R2 | XCUITest element types for iOS 26 tabs (`tabBars.buttons` vs `buttons`), the search tab (a separate button), and toolbar groups may differ from today's. The `BackButton` identifier already changed in the iOS 27 toolbar. | `openTab` helper with fallbacks; assert by identifier, not type, where possible |
| R3 | A minimised tab bar or toolbar overflow (compact width, AX sizes) hides `toolbar.sort`/`toolbar.new` in a system overflow menu, so tests fail. | Tests scroll to the top first; keep at most 3 trailing items on iPhone; an AX-size UI run in U2 |
| R4 | `ImageRenderer` does not draw system glass; offscreen Mac shots miss the chrome. | State the limit in reviews (§8.2); Mac chrome verified by code review and tests only |
| R5 | SF Symbol names (`wand.and.stars`, `key.fill`, `icloud.slash`) unverified for the filled variants. | Check in SF Symbols during U2; a missing symbol shows nothing, and shots catch it |
| R6 | One decrypted item across Vault and Search tabs: a state bug could leave an item open on another tab. | `SearchModel` tests in U3; `closeDetail()` on tab change; the lock teardown unchanged |
| R7 | On the Mac, toolbar Save/Cancel in the detail column may be hidden or overflow at minimum width (520 pt). | Mac uitest at the minimum size; inline fallback on macOS (Q-U11) |
| R8 | `Form` rows with several buttons fire the wrong action without `.buttonStyle(.borderless)` (Reveal vs Copy). | The rule in §6.3; the existing UI tests tap Reveal, Hide and Copy separately and assert each |
| R9 | `ScreenshotTests.swift` builds views directly and may break as views change. | Update it in each task; it runs only with `URKEY_SCREENSHOT_DIR` set |

### iPhone Vault tab: sync icon and grouping (2026-11-28)

The sync state is one coloured icon in the toolbar next to Lock (`SyncStatusButton`, id `sync.indicator`): green cloud with
a check when synced, blue and pulsing while syncing, amber for offline, attention and update required, red for an error.
Tapping it opens a small popover with the words (and the picture for offline and update required). The banner row and the
navigation subtitle are gone. The list is grouped by type (Logins, Secure Notes, SSH Keys) when more than one type shows;
Sort ▸ "Group by type" (`toolbar.groupByType`, remembered) turns it off. The type filter in the title menu still narrows to one
type. The generated letter tiles no longer use red (it read as an error).

### Item view and editor on the Mac (2026-11-29)

The Mac item view and editor (`ItemDetailView`, `ItemEditorView`, building blocks in `Urkey/ItemChrome.swift`) are cards of labelled rows instead of a grouped Form. The structure follows common password-manager layouts; the
colours, wording and assets are UrKey's own. Since 2026-12-30 the iPhone and iPad use the same views.

**Changed 2026-12-29** (design-principles §3.8): the cards lost their border, a revealed or generated password has coloured digits and
symbols, Copy shows a check, the digits of a new one-time code roll. On iPhone and iPad the fields of an item are the rows of one section,
each with its accent label, instead of one section per field, and the one-time code has the Mac's ring in place of the system gauge.

**Changed 2026-12-30, Mac** (the iPhone follows below; design-principles §3.8; the owner found the change above too small). It replaces what the text below says
about the same parts:
- The window is one split view: the sidebar, and beside it a page (`surface0`) with the item list as a panel (its width can be dragged,
  230 to 400 pt) and the open item, the editor or the overview; or the generator. Sidebar and list draw their own rows, so that one
  highlight can glide between them; they answer the keys of a system list.
- Sort moved from the toolbar to the list's header (`toolbar.sort` keeps its id), beside the number of items (`list.count`).
- No item open: the overview (`detail.empty`, `overview.*`; screens.md §3.6). An empty vault keeps the picture.
- Item view: labels are grey and start with a capital; Copy is always visible; the strength of a revealed password is a word and a bar
  under it (`StrengthLine`); the one-time code is a row of tiles on the page with a ring that holds the seconds.
- Buttons: `PillButtonStyle`, white, or the accent for the main one, also on the lock and welcome screens (`primaryAction`,
  `secondaryAction`) and in every sheet (`dialogAction`, `dialogButton`). Generator: `GlideSegments`, `GlassSlider`, `CheckStyle`; VoiceOver gets the system controls they stand for.
- **No toast on the Mac** (replaces §6.5 there): the copied field lights up and says so (`CopyMark`, `CopyLabel`, id `copied`); in the menu
  bar panel the login's row does (`MenuBarModel.copiedRow`), and only a failure has a line of its own (`menubar.feedback`). `ToastCenter`
  is gone.
- Settings: cards on the page (`SettingsForm`, `SettingsSection`; the system form on iOS), actions as rows with an arrow, own switches.
  The window is 600 × 540. Its tabs stay the system's. Fields in sheets and setup screens: `fieldBox`.
- Menu bar panel: the page colour, a search pill, the logins as one card, no lines. SSH dialogs: the same page and pills instead of the
  system material; Return still denies, so Deny is the accent button.

**Changed 2026-12-30, iPhone and iPad** (owner: "apply the updated style for web and iOS"):
- Item page, editor and generator are the Mac's views with 16 pt margins and 44 pt touch areas. Edit and More, Cancel and Save stay in the
  navigation bar. Rows stack at the accessibility text sizes. New on the iPhone: tags can be edited, and the dates footer.
- Vault tab: three type cards above the items (`types.login`, `types.note`, `types.ssh_key`). Lists stay system lists on the page colour,
  so swipes, edit mode and VoiceOver actions are unchanged. Forms are `CardForm`, sheets `dialogPage`.
- Copy lights up the field (id `copied`); the id `toast` no longer exists. The Live Activity countdown is unchanged.
- Differs from §3 rule 2: the page has a colour of its own (`Theme.surface0`) behind the lists. Bars stay untouched.

**Item view.** A 60 pt tile (icon, else letter tile, else type glyph) and the title in `title.bold` (it wraps) with the type under it;
Edit and More (`detail.edit`, `detail.more`) at the trailing end (in a narrow column, below 420 pt, they share the tile's row and the
title takes the full width). A *field card* (`cardSurface`: surface fill, 20 pt corners, a soft shadow in light, a hairline in dark; hairline dividers) holds the rows, each a
small accent-coloured label above the value: username (Copy appears on hover or keyboard focus, always reachable for VoiceOver),
password (dots or the value in mono; Reveal/Hide and Copy as icon buttons; once revealed, an *estimated* strength word and a small ring,
`PasswordStrength`, never computed from a hidden value), one-time code (grouped code, countdown ring, Copy), websites (the host
in the accent colour and the rest secondary, an open button for http/https only). Notes sit in a card of their own, tags are chips.
The footer is a disclosure "Last edited <date>" that expands to "Added <date>", in the system date style (`createdAt`/`updatedAt` are
plain timestamps now exposed on `ItemDetail`). SSH keys and notes get the same cards with their own fields. Copy, the 30 s clipboard
clear and the 30 s reveal auto-hide are unchanged.

**Editor.** The 60 pt icon tile is the icon menu (`editor.icon.button`) beside a large filled title field ("Enter a title",
`editor.title`). A field card holds username and password (accent label above a plain input; the password has a show/hide eye and the
generator wand, `editor.generate`, with the popover as before); the website is its own card (the model keeps a single address, so
there is no "Add another website" row). "Add more" (`editor.addMore`) is a disclosure that holds the one-time password
(`TotpEditorBlock`; `editor.totp.*` unchanged) and starts expanded when the item already has one. Notes are a soft card
(`editor.notes`), tags a row of chips with an "Add tag" pill (`editor.tags.add`; the model validates like vault-core: at most 20 tags of
1 to 50 characters, no duplicates). The SSH key editor shows the key card with an import row (`editor.importSSH`); the note editor makes
notes the main card. Save and Cancel are in a bar above the title (Q-U11). Review shots: `scripts/apple.sh shots mac --debug`, files 08 to 13e.
