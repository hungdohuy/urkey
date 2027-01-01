#if os(macOS)
import AppKit
import Observation
import SwiftUI
import UrkeyAppModel

// The menu bar item and its panel (docs/ux/menu-bar-quick-access.md §4). Our own `NSStatusItem` and `NSPanel`: SwiftUI's
// `MenuBarExtra` has no way to open or close its window from code, and since macOS 27 its button has no action to call.

/// Opens the scenes of the app from outside of them: the panel is not part of a scene, so it has no `openWindow` of its own.
@MainActor
enum AppScenes {
    fileprivate static var openWindow: OpenWindowAction?
    fileprivate static var openSettings: OpenSettingsAction?

    static func showMainWindow() {
        NSApp.setActivationPolicy(.regular)   // first: without a Dock icon it cannot come to the front properly
        openWindow?(id: "main")
        NSApp.activate()
    }

    static func showSettings() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        openSettings?()
    }
}

private struct SceneActionsReader: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    func body(content: Content) -> some View {
        content.onAppear {
            AppScenes.openWindow = openWindow
            AppScenes.openSettings = openSettings
        }
    }
}

extension View {
    /// On the content of the main window, which opens with the app.
    func keepsSceneActions() -> some View { modifier(SceneActionsReader()) }

    /// The edge of the borderless panel.
    func menuBarPanelShape(isWide: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: isWide ? QuickAccessLayout.barHeight / 2 : Theme.radiusL, style: isWide ? .circular : .continuous)
        return clipShape(shape).overlay { shape.strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
    }
}

/// Where the panel is and how wide: small below the menu bar item, or wide where Spotlight opens, with the keys written out.
@MainActor
@Observable
final class QuickAccessLayout {
    var isWide: Bool
    /// The wide panel before anything is typed: only this.
    static let barHeight: CGFloat = 56
    init(isWide: Bool = false) { self.isWide = isWide }
}

/// Borderless, but it takes the keyboard for the search. It does not activate UrKey: the app the user was in stays the
/// active one, and has the keyboard again as soon as the panel closes.
private final class QuickAccessPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The popover with the edge of its layout.
private struct PanelContent: View {
    let model: MenuBarModel
    let actions: MenuBarActions
    let layout: QuickAccessLayout

    var body: some View {
        MenuBarPopover(model: model, actions: actions, layout: layout).menuBarPanelShape(isWide: layout.isWide)
    }
}

@MainActor
final class MenuBarController: NSObject, NSWindowDelegate {
    private let model: MenuBarModel
    private var item: NSStatusItem?
    private var visibility: NSKeyValueObservation?
    private(set) var panel: NSPanel?
    private let layout = QuickAccessLayout()
    /// The middle of the panel's top edge and the screen it is on: whatever its size becomes, it keeps this place.
    private var anchor = (middle: CGFloat(0), top: CGFloat(0), area: NSRect.zero)
    private var closedAt = Date.distantPast

    var isOpen: Bool { panel?.isVisible == true }

    init(model: MenuBarModel) {
        self.model = model
        super.init()
    }

    /// Shows the item while "Show UrKey in the menu bar" is on. Call it once the app runs.
    func start() {
        withObservationTracking { updateItem(shown: model.isEnabled) } onChange: { [weak self] in
            Task { @MainActor in self?.start() }
        }
    }

    private func updateItem(shown: Bool) {
        guard shown else {
            close()
            visibility = nil
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        guard item == nil else { return }
        let new = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        new.autosaveName = "UrKey"   // macOS remembers its place
        new.behavior = .removalAllowed
        new.isVisible = true
        if let button = new.button {
            let glyph = NSImage(named: "MenuBarGlyph")
            glyph?.isTemplate = true
            button.image = glyph
            button.toolTip = "UrKey"
            button.setAccessibilityTitle("UrKey")
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: .leftMouseDown)
        }
        item = new
        // Dragged out of the menu bar with ⌘: the same as turning it off in Settings.
        visibility = new.observe(\.isVisible, options: .new) { [weak self] _, change in
            guard change.newValue == false else { return }
            Task { @MainActor in self?.model.setEnabled(false) }
        }
    }

    /// A click while the panel is open has already closed it (it lost the keyboard); that click must not open it again.
    @objc private func clicked() {
        if isOpen { close() } else if Date().timeIntervalSince(closedAt) > 0.3 { open(wide: false) }
    }

    /// The shortcut: opens the wide panel, or closes an open one.
    func toggle() { if isOpen { close() } else { open(wide: true) } }

    func open(wide: Bool) {
        layout.isWide = wide
        let panel = panel ?? makePanel()
        self.panel = panel
        anchor = place(wide: wide)
        fit(panel, to: panel.frame.size)
        panel.contentView?.layoutSubtreeIfNeeded()   // the content of this layout gives the size, before the panel is seen
        panel.makeKeyAndOrderFront(nil)
        item?.button?.highlight(!wide)
    }

    func close() {
        guard isOpen else { return }
        closedAt = Date()
        panel?.orderOut(nil)
        item?.button?.highlight(false)
    }

    private func makePanel() -> NSPanel {
        let panel = QuickAccessPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "UrKey"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .utilityWindow
        panel.delegate = self
        let actions = MenuBarActions(
            showMainWindow: { [weak self] in
                self?.close()
                AppScenes.showMainWindow()
            },
            showSettings: { [weak self] in
                self?.close()
                AppScenes.showSettings()
            },
            closePopover: { [weak self] in self?.close() },
            quit: { NSApp.terminate(nil) })
        let content = PanelContent(model: model, actions: actions, layout: layout)
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] size in
                guard let self, let panel = self.panel else { return }
                self.fit(panel, to: size)
            }
        let hosting = NSHostingView(rootView: content)
        hosting.sizingOptions = []   // the panel follows the content here, from its top edge
        panel.contentView = hosting
        return panel
    }

    /// On the screen with the mouse pointer. Wide: in the middle, a fifth of the way down, like Spotlight; the results grow downwards.
    /// Otherwise below the menu bar item, which every screen has at the same distance from its right edge.
    private func place(wide: Bool) -> (middle: CGFloat, top: CGFloat, area: NSRect) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return anchor }
        let area = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        if wide { return (area.midX, area.maxY - area.height * 0.2, area) }
        guard let window = item?.button?.window, let home = window.screen else { return (area.maxX, area.maxY, area) }
        return (screen.frame.maxX - (home.frame.maxX - window.frame.midX), area.maxY, area)
    }

    private func fit(_ panel: NSPanel, to size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let x = min(max(anchor.middle - size.width / 2, anchor.area.minX), anchor.area.maxX - size.width)
        // Whole points, so that the top edge does not move by a fraction when the height changes.
        let height = size.height.rounded(.up)
        let frame = NSRect(x: x.rounded(), y: anchor.top.rounded() - height, width: size.width, height: height)
        guard panel.frame != frame else { return }
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    // MARK: NSWindowDelegate

    func windowDidBecomeKey(_ notification: Notification) { Task { await model.popoverDidOpen() } }

    /// A click anywhere else, or closing it: the query and rows go after 30 s.
    func windowDidResignKey(_ notification: Notification) {
        close()
        model.popoverDidClose()
    }
}
#endif
