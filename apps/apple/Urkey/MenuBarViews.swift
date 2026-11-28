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
            context.coordinator.observe(window)
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    @MainActor
    final class Coordinator {
        private let model: MenuBarModel
        nonisolated(unsafe) private var tokens: [any NSObjectProtocol] = []
        init(model: MenuBarModel) { self.model = model }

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

/// The popover: locked prompt, unavailable note, or search with rows. System materials only (the
/// window style supplies the background), so Reduce Transparency needs nothing from us.
struct MenuBarPopover: View {
    @Bindable var model: MenuBarModel
    let actions: MenuBarActions
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            switch model.state {
            case .unlocked: unlocked
            case .locked: locked
            case .unavailable: unavailable
            }
            Divider()
            footer
        }
        .frame(width: 340)
        .task { await model.popoverDidOpen() }
        .onExitCommand { actions.closePopover() }
    }

    // MARK: locked

    private var locked: some View {
        VStack(spacing: Theme.space3) {
            Image(systemName: "lock.fill").font(.title).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("UrKey is locked").font(.headline)
                .accessibilityIdentifier("menubar.locked")
            Text("Unlock to search and copy your logins.").font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let kind = model.biometricOption {
                Button { Task { await model.unlockWithBiometrics() } } label: {
                    Label("Unlock with \(kind.displayName)", systemImage: kind == .faceID ? "faceid" : "touchid").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large).tint(Theme.accent)
                .accessibilityIdentifier("menubar.unlockBiometric")
                Button("Unlock UrKey…") { actions.showMainWindow() }
                    .accessibilityIdentifier("menubar.unlock")
            } else {
                Button { actions.showMainWindow() } label: { Text("Unlock UrKey…").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).controlSize(.large).tint(Theme.accent)
                    .accessibilityIdentifier("menubar.unlock")
            }
        }
        .padding(Theme.space4)
        .frame(maxWidth: .infinity)
    }

    private var unavailable: some View {
        VStack(spacing: Theme.space3) {
            Image(systemName: "key.fill").font(.title).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("Open UrKey to continue").font(.headline)
                .accessibilityIdentifier("menubar.unavailable")
        }
        .padding(Theme.space6)
        .frame(maxWidth: .infinity)
    }

    // MARK: unlocked

    private var unlocked: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.space2) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Search logins", text: $model.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit { Task { await model.performPrimaryAction() } }
                    .onKeyPress(.downArrow) { model.moveSelection(by: 1); return .handled }
                    .onKeyPress(.upArrow) { model.moveSelection(by: -1); return .handled }
                    .accessibilityLabel("Search logins")
                    .accessibilityIdentifier("menubar.search")
            }
            .padding(.horizontal, Theme.space3).padding(.vertical, Theme.space3)
            .onAppear { searchFocused = true }
            .onChange(of: model.query) { _, _ in Task { await model.refresh() } }
            Divider()
            if model.rows.isEmpty {
                VStack(spacing: Theme.space2) {
                    if model.query.isEmpty { Illustration(.menubarEmpty) }
                    Text(model.query.isEmpty ? "No logins yet" : "No logins match “\(model.query)”")
                        .font(.callout).foregroundStyle(.secondary)
                        .accessibilityIdentifier("menubar.empty")
                }
                .padding(Theme.space6)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                            MenuBarRowView(row: row, index: index, selected: model.selectedIndex == index, model: model, actions: actions)
                        }
                    }
                    .padding(Theme.space2)
                }
                .frame(maxHeight: 340)
            }
            if let feedback = model.feedback {
                Label(feedback, systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, Theme.space3).padding(.bottom, Theme.space2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("menubar.feedback")
            }
        }
    }

    // MARK: footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.state == .unlocked {
                FooterButton("Lock Now", "lock.fill", id: "menubar.lock", shortcut: "⌘L") {
                    model.lockNow()
                    actions.closePopover()
                }
                .keyboardShortcut("l", modifiers: .command)
            }
            FooterButton("Open UrKey", "macwindow", id: "menubar.open") { actions.showMainWindow() }
            FooterButton("Settings…", "gearshape", id: "menubar.settings", shortcut: "⌘,") { actions.showSettings() }
            FooterButton("Quit UrKey", "power", id: "menubar.quit", shortcut: "⌘Q") { actions.quit() }
        }
        .padding(Theme.space2)
    }
}

private struct FooterButton: View {
    let title: String
    let symbol: String
    let id: String
    var shortcut: String?
    let action: () -> Void

    init(_ title: String, _ symbol: String, id: String, shortcut: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.id = id
        self.shortcut = shortcut
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.space2) {
                Image(systemName: symbol).frame(width: 20).accessibilityHidden(true)
                Text(title)
                Spacer(minLength: Theme.space2)
                if let shortcut { Text(shortcut).foregroundStyle(.tertiary).accessibilityHidden(true) }
            }
            .contentShape(Rectangle())
            .padding(.horizontal, Theme.space2).padding(.vertical, Theme.space1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }
}

/// One login: the row copies the password, the menu has every other action. Summary text only.
private struct MenuBarRowView: View {
    let row: MenuBarRow
    let index: Int
    let selected: Bool
    let model: MenuBarModel
    let actions: MenuBarActions

    var body: some View {
        HStack(spacing: Theme.space2) {
            Button { Task { await model.copyPassword(row.id) } } label: {
                HStack(spacing: Theme.space3) {
                    TypeTile(kind: .login, size: 28, iconPNG: row.iconPng, letterTitle: row.title)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.title).font(.body.weight(.medium)).lineLimit(1)
                        if !row.detail.isEmpty {
                            Text(row.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copy password for \(row.title)")
            .accessibilityHint(row.detail.isEmpty ? "" : "Login \(row.detail)")
            .accessibilityIdentifier("menubar.copyPassword.\(index)")

            Menu {
                Button("Copy Username") { Task { await model.copyUsername(row.id) } }
                    .accessibilityIdentifier("menubar.copyUsername")
                Button("Copy Password") { Task { await model.copyPassword(row.id) } }
                    .accessibilityIdentifier("menubar.copyPassword")
                if row.hasTotp {
                    Button("Copy One-Time Code") { Task { await model.copyOneTimeCode(row.id) } }
                        .accessibilityIdentifier("menubar.copyCode")
                }
                Divider()
                Button("Open in UrKey") {
                    Task {
                        if await model.openInApp(row.id) { actions.showMainWindow() }
                    }
                }
                .accessibilityIdentifier("menubar.openInApp")
                if row.hasWebsite {
                    Button("Open Website") { Task { await model.openWebsite(row.id) } }
                        .accessibilityIdentifier("menubar.openWebsite")
                }
            } label: {
                Image(systemName: "ellipsis.circle").imageScale(.large)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("More actions for \(row.title)")
            .accessibilityIdentifier("menubar.more.\(index)")
        }
        .padding(.horizontal, Theme.space2).padding(.vertical, Theme.space1)
        .background(selected ? Theme.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: Theme.radiusS, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("menubar.row.\(index)")
    }
}
#endif
