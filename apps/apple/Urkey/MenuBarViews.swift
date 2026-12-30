#if os(macOS)
import AppKit
import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// What the popover can ask of the app around it (windows, Settings, quitting). Closures, so the
/// popover view itself renders offscreen without a running scene.
struct MenuBarActions {
    var showMainWindow: () -> Void = {}
    var showSettings: () -> Void = {}
    var closePopover: () -> Void = {}
    var quit: () -> Void = {}
}

/// The content of the menu bar extra (menu-bar-quick-access.md): hosts the popover, listens to its
/// window gaining and losing focus, and supplies the scene-level actions.
struct MenuBarContent: View {
    let model: MenuBarModel
    @Environment(\.openWindow) private var openWindow
    @State private var window: NSWindow?

    var body: some View {
        MenuBarPopover(model: model, actions: actions)
            .background(PopoverWindowReader(window: $window, model: model))
    }

    private var actions: MenuBarActions {
        MenuBarActions(
            showMainWindow: {
                openWindow(id: "main")
                NSApp.activate()
            },
            showSettings: {
                NSApp.activate()
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            },
            closePopover: { if window?.isVisible == true { _ = StatusItemPresenter.present() } },
            quit: { NSApp.terminate(nil) })
    }
}

/// Reports the popover window's focus to the model: opening refreshes the rows, losing focus starts the
/// 30 s clear timer. (`MenuBarExtra`'s window keeps its view alive, so `onAppear` is not enough.)
private struct PopoverWindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?
    let model: MenuBarModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            guard let window = view?.window else { return }
            self.window = window
            window.allowsToolTipsWhenApplicationIsInactive = true   // the panel opens without activating UrKey
            context.coordinator.observe(window)
            if let view { context.coordinator.stopBlending(above: view) }
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    @MainActor
    final class Coordinator {
        private let model: MenuBarModel
        nonisolated(unsafe) private var tokens: [any NSObjectProtocol] = []
        private var appearance: NSKeyValueObservation?
        init(model: MenuBarModel) { self.model = model }

        /// Inside a see-through window the system's controls draw blended text too. The plain light or dark appearance
        /// of the app, on the content just below the see-through view, turns that off.
        func stopBlending(above view: NSView) {
            var content = view
            while let parent = content.superview, !(parent is NSVisualEffectView) { content = parent }
            appearance = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak content] _, _ in
                MainActor.assumeIsolated { content?.appearance = NSApp.effectiveAppearance }
            }
        }

        func observe(_ window: NSWindow) {
            guard tokens.isEmpty else { return }
            let center = NotificationCenter.default
            tokens.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [model] _ in
                Task { @MainActor in await model.popoverDidOpen() }
            })
            tokens.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [model] _ in
                Task { @MainActor in model.popoverDidClose() }
            })
        }

        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }
}

/// The popover: locked prompt, unavailable note, or search with rows. On a solid surface with the app's own text colours:
/// on the see-through panel macOS blends the text with what is behind it, which makes it black and rough, most of all on
/// a display that is not Retina.
struct MenuBarPopover: View {
    @Bindable var model: MenuBarModel
    let actions: MenuBarActions
    @FocusState private var searchFocused: Bool
    @Namespace private var highlight

    var body: some View {
        VStack(spacing: 0) {
            switch model.state {
            case .unlocked:
                if let generator = model.generator { generatorPanel(generator) } else { unlocked }
            case .locked: locked
            case .unavailable: unavailable
            }
            footer
        }
        .frame(width: 323)
        .foregroundStyle(Theme.text1)   // one colour: the lines and slider tracks take their strength from it
        .background(Theme.surface0)
        .overlayPreferenceValue(PanelTipKey.self) { PanelTipLayer(tip: $0) }
        .environment(\.backgroundMaterial, nil)
        .task { await model.popoverDidOpen() }
        .onChange(of: model.state) { _, _ in updateListening() }
        .onChange(of: model.feedback) { _, said in if let said { AccessibilityNotification.Announcement(said).post() } }
        // The panel can stay the key window while the Mac is locked or asleep.
        .onChange(of: MacScreen.shared.isInUse) { _, _ in updateListening() }
        .onExitCommand { if model.generator == nil { actions.closePopover() } else { model.closeGenerator() } }
    }

    // MARK: locked and not set up

    private var locked: some View {
        MenuBarPrompt(
            .locked, "UrKey is locked", model.touchIDSurface != nil ? "Touch ID to unlock." : "Unlock to search and copy your logins.",
            surface: model.touchIDSurface, id: "menubar.locked"
        ) {
            if model.asksForTouchID, !model.needsTouchIDRetry {
                usePassword
            } else if let kind = model.biometricOption {
                Button { model.askForTouchID() } label: {
                    Label("Unlock with \(kind.displayName)", systemImage: kind == .faceID ? "faceid" : "touchid")
                }
                .buttonStyle(PillButtonStyle(kind: .accent, wide: true))
                .accessibilityIdentifier("menubar.unlockBiometric")
                usePassword
            } else {
                Button("Unlock UrKey…") { actions.showMainWindow() }
                    .buttonStyle(PillButtonStyle(kind: .accent, wide: true))
                    .accessibilityIdentifier("menubar.unlock")
            }
        }
    }

    private func updateListening() {
        guard model.isOpen, model.state == .locked else { return }
        if MacScreen.shared.isInUse { Task { await model.popoverDidOpen() } } else { model.stopListening() }
    }

    private var usePassword: some View {
        Button("Use master password") {
            model.usePassword()
            actions.showMainWindow()
        }
        .linkButtonStyle()
        .foregroundStyle(Theme.accent)
        .accessibilityIdentifier("menubar.unlock")
    }

    private var unavailable: some View {
        let step = model.setupStep
        return MenuBarPrompt(step.picture, step.title, step.text, id: "menubar.unavailable") {
            Button(step.button) { actions.showMainWindow() }
                .buttonStyle(PillButtonStyle(kind: .accent, wide: true))
                .accessibilityIdentifier("menubar.open")
        }
    }

    // MARK: unlocked

    private var unlocked: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.space2) {
                Image(.search).foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Search logins", text: $model.query)
                    .textFieldStyle(.plain).font(.body)
                    .focused($searchFocused)
                    .onSubmit { Task { await model.performPrimaryAction() } }
                    .onKeyPress(.downArrow) { model.moveSelection(by: 1); return .handled }
                    .onKeyPress(.upArrow) { model.moveSelection(by: -1); return .handled }
                    .accessibilityLabel("Search logins")
                    .accessibilityIdentifier("menubar.search")
            }
            .padding(.horizontal, Theme.space3).frame(height: 40)
            .raised(Capsule(style: .circular))
            .padding(Theme.space3)
            .onAppear { searchFocused = true }
            .onChange(of: model.query) { _, _ in Task { await model.refresh() } }
            if model.rows.isEmpty {
                VStack(spacing: Theme.space2) {
                    if model.query.isEmpty { Illustration(.menubarEmpty) }
                    Text(model.query.isEmpty ? "No logins yet" : "No logins match “\(model.query)”")
                        .font(.callout).foregroundStyle(.secondary)
                        .accessibilityIdentifier("menubar.empty")
                }
                .padding(Theme.space6)
            } else {
                if model.query.isEmpty {
                    Text("Recent").font(.callout.weight(.medium)).foregroundStyle(Theme.text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Theme.space3 + 6 + Theme.space2).padding(.bottom, Theme.space1)
                        .accessibilityAddTraits(.isHeader)
                }
                // 3 recent logins or at most 8 matches (MenuBarModel), so the panel is exactly as tall as its content.
                VStack(spacing: 2) {
                    ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                        MenuBarRowView(row: row, index: index, selected: model.selectedIndex == index, highlight: highlight, model: model, actions: actions)
                    }
                }
                .motion(Motion.quick, value: model.selectedIndex)
                .padding(6)
                .cardSurface()
                .padding(.horizontal, Theme.space3).padding(.bottom, Theme.space2)
            }
            feedbackLine
        }
    }

    /// What went wrong. A copy is said in the row it copied from, or beside the generated value.
    @ViewBuilder private var feedbackLine: some View {
        if let feedback = model.feedback, model.copiedRow == nil {
            Label(feedback, icon: .info)
                .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, Theme.space4).padding(.vertical, Theme.space1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("menubar.feedback")
        }
    }

    // MARK: password generator

    /// The same generator as the main window's, in place of the search: the arrow or Esc goes back.
    private func generatorPanel(_ generator: GeneratorModel) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.space1) {
                BarIcon("Back to search", .back, id: "menubar.generator.back", shortcut: "Esc") { model.closeGenerator() }
                Text("Generator").font(.headline).fixedSize()
                Spacer()
                GeneratorKindPicker(model: generator).controlSize(.small).fixedSize()
            }
            .padding(.leading, Theme.space2).padding(.trailing, Theme.space3).padding(.top, Theme.space2)
            GeneratorView(model: generator, onCopy: { model.copyGenerated() }, copied: model.feedback)
        }
    }

    // MARK: footer

    /// One slim bar. Locked and before setup, the button above already opens UrKey and Settings has nothing to show,
    /// so only Quit is left.
    private var footer: some View {
        HStack(spacing: Theme.space1) {
            if model.state == .unlocked {
                Button("Open UrKey") { actions.showMainWindow() }
                    .buttonStyle(PillButtonStyle(height: 28))
                    .accessibilityIdentifier("menubar.open")
                Spacer()
                if model.generator == nil {
                    BarIcon("Password Generator", .generate, id: "menubar.generator", shortcut: "⌘G") { model.openGenerator() }
                        .keyboardShortcut("g", modifiers: .command)
                }
                BarIcon("Lock Now", .lock, id: "menubar.lock", shortcut: "⌘L") {
                    model.lockNow()
                    actions.closePopover()
                }
                .keyboardShortcut("l", modifiers: .command)
                BarIcon("Settings…", .settings, id: "menubar.settings", shortcut: "⌘,") { actions.showSettings() }
            } else {
                Wordmark(size: 13).padding(.leading, Theme.space2)
                Spacer()
            }
            BarIcon("Quit UrKey", .quit, id: "menubar.quit", shortcut: "⌘Q") { actions.quit() }
        }
        .padding(.horizontal, Theme.space3).padding(.top, Theme.space1).padding(.bottom, Theme.space3)
    }
}

/// A picture, a title, one line and the one action: the panel while there is nothing to search.
private struct MenuBarPrompt<Actions: View>: View {
    let picture: Illustration.Kind
    let title: String
    let text: String
    let surface: BiometricSurface?
    let id: String
    @ViewBuilder let buttons: Actions

    /// `surface`: Apple's fingerprint is the picture while the sensor waits.
    init(
        _ picture: Illustration.Kind, _ title: String, _ text: String, surface: BiometricSurface? = nil, id: String,
        @ViewBuilder buttons: () -> Actions
    ) {
        self.picture = picture
        self.title = title
        self.text = text
        self.surface = surface
        self.id = id
        self.buttons = buttons()
    }

    var body: some View {
        VStack(spacing: Theme.space4) {
            Group {
                if let surface {
                    TouchIDView(surface: surface).id(ObjectIdentifier(surface)).frame(width: 64, height: 64)
                } else {
                    Illustration(picture, size: 104)
                }
            }
            .frame(height: 104)
            VStack(spacing: Theme.space1) {
                Text(title).font(.title3.weight(.semibold))
                    .accessibilityIdentifier(id)
                Text(text).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            VStack(spacing: Theme.space2) { buttons }
        }
        .padding(.horizontal, Theme.space6).padding(.top, Theme.space4).padding(.bottom, Theme.space6)
        .frame(maxWidth: .infinity)
    }
}

private extension MenuBarModel {
    /// What to do in the main window before the panel can be used.
    var setupStep: (picture: Illustration.Kind, title: String, text: String, button: String) {
        switch setupState {
        case .notSetUp: (.welcome, "Set up UrKey", "Create a vault or sign in. Then your logins are one click away here.", "Get Started")
        case .emergencyKit: (.kit, "Save your Emergency Kit", "One step left before your vault is ready.", "Continue in UrKey")
        case .removed: (.deviceRemoved, "This Mac was removed", "Open UrKey to see what you can do.", "Open UrKey")
        case .other: (.welcome, "Open UrKey to continue", "UrKey needs you in its main window.", "Open UrKey")
        }
    }
}

/// A tooltip drawn by the panel itself: macOS shows its own only in the active app, and the panel never activates UrKey.
/// The control says where it is; the panel draws the text above everything (`PanelTipLayer`). VoiceOver has the control's label.
private struct PanelTip: ViewModifier {
    let text: String
    @Environment(\.shownPanelTip) private var forced
    @State private var hovering = false
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                hovering = inside
                if !inside { isShown = false }
            }
            .task(id: hovering) {
                guard hovering else { return }
                try? await Task.sleep(for: .milliseconds(400))
                if !Task.isCancelled { isShown = true }
            }
            .anchorPreference(key: PanelTipKey.self, value: .bounds) { isShown || forced == text ? PanelTipKey.Tip(text: text, anchor: $0) : nil }
    }
}

private struct PanelTipKey: PreferenceKey {
    struct Tip { let text: String, anchor: Anchor<CGRect> }
    static var defaultValue: Tip? { nil }
    static func reduce(value: inout Tip?, nextValue: () -> Tip?) { value = value ?? nextValue() }
}

/// Draws the tooltip above its control, or below one at the top, and never past the edges of the panel.
private struct PanelTipLayer: View {
    let tip: PanelTipKey.Tip?
    @State private var size = CGSize.zero

    var body: some View {
        GeometryReader { panel in
            if let tip {
                let control = panel[tip.anchor], margin = Theme.space2
                let above = control.minY - size.height - 3
                Text(tip.text).font(.caption.weight(.medium)).foregroundStyle(Theme.surface0).lineLimit(1).fixedSize()
                    .padding(.horizontal, Theme.space2).padding(.vertical, Theme.space1)
                    .background(Theme.text1, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                    .offset(
                        x: min(max(control.midX - size.width / 2, margin), max(panel.size.width - size.width - margin, margin)),
                        y: above >= margin ? above : control.maxY + 3)
                    .opacity(size == .zero ? 0 : 1)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    /// Shows one tooltip without a pointer (screenshots).
    @Entry var shownPanelTip: String?
}

private extension View {
    func panelTip(_ text: String) -> some View { modifier(PanelTip(text: text)) }
}

private struct BarIcon: View {
    let title: String
    let icon: AppIcon
    let id: String
    let shortcut: String
    let action: () -> Void

    init(_ title: String, _ icon: AppIcon, id: String, shortcut: String, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.id = id
        self.shortcut = shortcut
        self.action = action
    }

    var body: some View {
        Button(action: action) { Image(icon).frame(width: 30, height: 30) }
            .buttonStyle(IconPressStyle())
            .panelTip("\(title) (\(shortcut))")
            .accessibilityLabel(title)
            .accessibilityIdentifier(id)
    }
}

/// One login: the row copies the password, a button each the username and the one-time code, a menu opens it. Summary text only.
private struct MenuBarRowView: View {
    let row: MenuBarRow
    let index: Int
    let selected: Bool
    /// One highlight slides to the chosen row (design-principles.md §3.8).
    let highlight: Namespace.ID
    let model: MenuBarModel
    let actions: MenuBarActions
    @State private var hovering = false

    /// What this row says for a moment after something of it was copied.
    private var copied: String? { model.copiedRow == row.id ? model.feedback : nil }

    var body: some View {
        HStack(spacing: Theme.space2) {
            Button { Task { await model.copyMain(row) } } label: {
                HStack(spacing: Theme.space3) {
                    TypeTile(kind: .login, size: 32, iconPNG: row.iconPng, letterTitle: row.title)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.title).font(.body.weight(.medium)).lineLimit(1)
                        if copied != nil, let note = model.copiedNote {
                            Text(note).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).lineLimit(1)
                                .transition(.opacity)
                        } else if !row.detail.isEmpty {
                            Text(row.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                .transition(.opacity)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .panelTip(row.hasPassword ? "Copy password" : "Copy username")
            .accessibilityLabel("Copy \(row.hasPassword ? "password" : "username") for \(row.title)")
            .accessibilityValue(copied ?? "")
            .accessibilityHint(row.detail.isEmpty ? "" : "Login \(row.detail)")
            .accessibilityIdentifier("menubar.row.main.\(index)")

            // The username last, so that it stands in the same column in every row.
            HStack(spacing: 0) {
                if row.hasTotp { copyButton(.oneTimeCode, .oneTimeCode, "Copy one-time code", id: "copyCode") }
                if row.hasUsername { copyButton(.username, .username, "Copy username", id: "copyUsername") }
            }

            Menu {
                Button("Open in UrKey", icon: .login) {
                    Task {
                        if await model.openInApp(row.id) { actions.showMainWindow() }
                    }
                }
                .accessibilityIdentifier("menubar.openInApp")
                if row.hasWebsite {
                    Button("Open Website", icon: .openWebsite) { Task { await model.openWebsite(row.id) } }
                        .accessibilityIdentifier("menubar.openWebsite")
                }
            } label: {
                Image(.more).imageScale(.large).foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("More actions for \(row.title)")
            .panelTip("More actions")
            .accessibilityIdentifier("menubar.more.\(index)")
        }
        .padding(.horizontal, Theme.space2).padding(.vertical, 6)
        .onHover { hovering = $0 }
        .copyLit(copied != nil)
        .copyMotion(copied)
        .background {
            let shape = RoundedRectangle(cornerRadius: Theme.radiusS, style: .continuous)
            if selected {
                shape.fill(Theme.accentTint).matchedGeometryEffect(id: "row", in: highlight)
            } else if hovering {
                shape.fill(.primary.opacity(0.06))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("menubar.row.\(index)")
    }

    private func copyButton(_ field: MenuBarField, _ icon: AppIcon, _ label: String, id: String) -> some View {
        let done = copied != nil && model.copiedField == field
        return Button { Task { await model.copy(field, of: row.id) } } label: {
            ZStack {
                Image(icon).opacity(done ? 0 : 1).scaleEffect(done ? 0.6 : 1)
                Image(.success).foregroundStyle(Theme.ok).opacity(done ? 1 : 0).scaleEffect(done ? 1 : 0.6)
            }
            .motion(Motion.quick, value: done)
            .frame(width: 28, height: 30)
        }
        .buttonStyle(IconPressStyle())
        .foregroundStyle(Theme.text2)
        .panelTip(label)
        .accessibilityLabel("\(label) for \(row.title)")
        .accessibilityIdentifier("menubar.\(id).\(index)")
    }
}
#endif
