#if os(macOS)
import AppKit
import Darwin
import LocalAuthentication
import SwiftUI
import UrkeyAppModel
import UrkeyKit

// The SSH dialogs, the Touch ID check and the process lookup (R-SSH-5, R-SSH-7; ADR 0023 and ADR 0030,
// docs/architecture/ssh-confirm.md §5). Each request shows one dialog; Touch ID is inside it. The program name is a hint, never "verified".

/// Looks up the executable behind a pid. Under the sandbox this can fail: the prompt then shows
/// the pid alone, and the request is never refused over a missing name.
struct ProcessInfoNamer: ProcessNamer {
    func programName(pid: UInt32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(Int32(pid), &buffer, UInt32(buffer.count))
        if length > 0 { return String(cString: buffer) }
        var name = [CChar](repeating: 0, count: 256)
        return proc_name(Int32(pid), &name, UInt32(name.count)) > 0 ? String(cString: name) : nil
    }
}

/// Touch ID as a presence check, asked inside the dialog that owns `surface`.
struct TouchIDCheck: PresenceCheck {
    func verify(reason: String, on surface: BiometricSurface) async -> PresenceResult {
        let context = surface.context
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else { return .unavailable }
        do {
            let passed = try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
            return passed ? .passed : .notPassed
        } catch let error as LAError where error.code == .biometryLockout {
            return .unavailable
        } catch {
            return .notPassed
        }
    }
}

/// A small floating panel. Non-activating: the program that asked stays the active app, and UrKey's windows
/// do not come to the front. It opens in the middle of the screen with the mouse pointer.
@MainActor
private func showPanel(_ view: some View) -> NSPanel {
    let panel = makePanel(view)
    panel.orderFrontRegardless()
    panel.makeKey()
    return panel
}

/// The panel in its place, not on screen yet.
@MainActor
func makePanel(_ view: some View) -> NSPanel {
    let panel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 420, height: 300),
        styleMask: [.titled, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
    panel.title = "UrKey"
    let content = NSHostingController(rootView: view)
    panel.contentViewController = content
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    // Its real size first: a panel that grows after it was placed is no longer in the middle.
    content.view.layoutSubtreeIfNeeded()
    panel.setContentSize(content.view.fittingSize)
    let mouse = NSEvent.mouseLocation
    if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
        let area = screen.visibleFrame, size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded()))
    }
    return panel
}

/// Shows the Allow dialog. Requests queue: one panel at a time. A cancelled request (timeout or
/// lock) closes its panel and answers deny.
struct PanelSSHPrompter: SSHPrompter {
    func ask(_ request: SSHRequest) async -> SSHReply {
        await SSHPromptCoordinator.shared.ask(request)
    }
}

@MainActor
final class SSHPromptCoordinator {
    static let shared = SSHPromptCoordinator()

    private final class Pending: @unchecked Sendable {   // touched on the main actor only
        let request: SSHRequest
        var continuation: CheckedContinuation<SSHReply, Never>?
        init(_ request: SSHRequest) { self.request = request }
    }

    private var queue: [Pending] = []
    private var panel: NSPanel?
    private var model: SSHPromptModel?

    func ask(_ request: SSHRequest) async -> SSHReply {
        let pending = Pending(request)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<SSHReply, Never>) in
                pending.continuation = continuation
                queue.append(pending)
                showNextIfIdle()
            }
        } onCancel: {
            Task { @MainActor in SSHPromptCoordinator.shared.finish(pending, .deny) }
        }
    }

    private func finish(_ pending: Pending, _ reply: SSHReply) {
        guard let continuation = pending.continuation else { return }
        pending.continuation = nil
        let wasCurrent = queue.first === pending
        queue.removeAll { $0 === pending }
        continuation.resume(returning: reply)
        if wasCurrent {
            model?.close()
            model = nil
            panel?.orderOut(nil)
            panel = nil
            showNextIfIdle()
        }
    }

    private func showNextIfIdle() {
        guard panel == nil, let next = queue.first else { return }
        let model = SSHPromptModel(request: next.request, presence: TouchIDCheck()) { [weak self] reply in
            self?.finish(next, reply)
        }
        self.model = model
        panel = showPanel(SSHPromptView(model: model))
    }
}

/// Shows the dialog of a request that found the vault locked (ADR 0030).
@MainActor
final class PanelSSHUnlockPresenter: SSHUnlockPresenting {
    private var panel: NSPanel?
    private var hidden: [Task<Void, Never>] = []

    /// Not behind the Mac's own lock screen or in another user's session: nobody would see who asks, and a
    /// finger meant for the Mac must not open the vault. Unknown counts as not visible.
    var canPresent: Bool {
        MacScreen.isUnlockedAndInFront
    }

    func present(_ model: SSHUnlockModel) {
        panel?.orderOut(nil)
        panel = showPanel(SSHUnlockView(model: model))
        // The screen locks or the Mac sleeps while it waits: a refusal, so the sensor stops too.
        hidden = [
            Task {
                for await _ in DistributedNotificationCenter.default().notifications(named: .init("com.apple.screenIsLocked")).map({ _ in }) {
                    model.cancel()
                }
            },
            Task {
                for await _ in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.willSleepNotification).map({ _ in }) {
                    model.cancel()
                }
            },
        ]
    }

    func dismiss() {
        hidden.forEach { $0.cancel() }
        hidden = []
        panel?.orderOut(nil)
        panel = nil
    }
}

// MARK: views

/// Whether the user is at this Mac session: awake, in front, and not behind the Mac's own lock screen, where a finger
/// is meant for the Mac.
@MainActor @Observable
final class MacScreen {
    static let shared = MacScreen()

    private(set) var isInUse = MacScreen.isUnlockedAndInFront
    private var isAsleep = false

    /// Unknown counts as no.
    static var isUnlockedAndInFront: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
            session[kCGSessionOnConsoleKey as String] as? Bool == true
        else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool != true
    }

    private init() {
        let workspace = NSWorkspace.shared.notificationCenter, distributed = DistributedNotificationCenter.default()
        watch(distributed, .init("com.apple.screenIsLocked")) { $0.isInUse = false }
        watch(distributed, .init("com.apple.screenIsUnlocked")) { $0.isInUse = !$0.isAsleep }
        watch(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.isInUse = false }
        watch(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.isInUse = !$0.isAsleep && Self.isUnlockedAndInFront }
        watch(workspace, NSWorkspace.willSleepNotification) { $0.isAsleep = true; $0.isInUse = false }
        watch(workspace, NSWorkspace.didWakeNotification) { $0.isAsleep = false; $0.isInUse = Self.isUnlockedAndInFront }
    }

    /// Lives as long as the app, so nothing is removed again.
    private func watch(_ center: NotificationCenter, _ name: Notification.Name, _ change: @escaping @MainActor (MacScreen) -> Void) {
        _ = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { change(self) } }
        }
    }
}

/// Apple's embedded Touch ID view of `surface`.
struct TouchIDView: NSViewRepresentable {
    let surface: BiometricSurface
    func makeNSView(context: Context) -> NSView { SteadyTouchIDView(surface.view) }
    func updateNSView(_ view: NSView, context: Context) {}
}

/// Keeps Apple's fingerprint from flickering. Apple fades it while something covers it, and macOS 27 also reports
/// "covered" about a second after a window stops drawing, until it draws again (for example when the mouse moves). So one
/// faint point behind the fingerprint keeps changing a little while it is on screen. A real cover is still noticed.
private final class SteadyTouchIDView: NSView {
    private let point = CALayer()

    init(_ fingerprint: NSView) {
        super.init(frame: .zero)
        wantsLayer = true
        point.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        point.backgroundColor = NSColor.black.cgColor
        point.opacity = 0.01
        layer?.addSublayer(point)
        fingerprint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(fingerprint)
        NSLayoutConstraint.activate([
            fingerprint.centerXAnchor.constraint(equalTo: centerXAnchor), fingerprint.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return point.removeAllAnimations() }
        // Drawn by the system: a timer of ours is sometimes held back for longer than the second.
        let steady = CAKeyframeAnimation(keyPath: "opacity")
        steady.values = [0.01, 0.02]
        steady.keyTimes = [0, 0.5, 1]
        steady.calculationMode = .discrete
        steady.duration = 0.8
        steady.repeatCount = .infinity
        steady.isRemovedOnCompletion = false
        steady.preferredFrameRateRange = CAFrameRateRange(minimum: 4, maximum: 15, preferred: 8)
        point.add(steady, forKey: "steady")
    }
}

/// The top of both dialogs, centered: a picture, the question and what answers it. While the sensor waits, Apple's
/// fingerprint is the picture, in the same place and size, so nothing moves when it appears.
private struct SSHDialogHeader: View {
    let illustration: Illustration.Kind
    let surface: BiometricSurface?
    let title: String
    let text: String
    let identifier: String

    var body: some View {
        VStack(spacing: Theme.space2) {
            Group {
                if let surface {
                    TouchIDView(surface: surface).id(ObjectIdentifier(surface))
                } else {
                    Illustration(illustration, size: Self.pictureSize)
                }
            }
            .frame(width: Self.pictureSize, height: Self.pictureSize)
            .accessibilityHidden(true)
            .padding(.bottom, Theme.space1)
            Text(title).font(.title3.weight(.semibold)).accessibilityIdentifier(identifier)
            Text(text).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("\(identifier).text")
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    /// The own size of Apple's view.
    private static let pictureSize: CGFloat = 64
}

/// Who asks and for what: the same card in both dialogs, with what of it was checked.
private struct SSHRequestCard: View {
    var fingerprint: String?
    let program: String?
    let pid: UInt32?
    let application: SSHApplication?
    let destination: String?

    var body: some View {
        VStack(spacing: Theme.space2) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Theme.space3, verticalSpacing: Theme.space2) {
                row("Requested by") { Text(requester).lineLimit(2).truncationMode(.middle) }
                if let application {
                    row("Started from") {
                        Text(application.name).lineLimit(1).truncationMode(.middle)
                            .help(application.path)
                            .accessibilityIdentifier("ssh.prompt.application")
                    }
                }
                if let fingerprint { row("Key") { code(fingerprint) } }
                if let destination { row("Server key") { code(destination) } }
            }
            .font(.caption)
            .padding(Theme.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .raised(RoundedRectangle(cornerRadius: Theme.radiusM, style: .continuous))
            Text(application == nil
                ? "The program name is not verified. UrKey could not check which app started it, so it asks each time."
                : "UrKey checked the application's signature. The program name is not verified.")
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ label: String, @ViewBuilder value: () -> some View) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            value().frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    /// A fingerprint is shown whole: people compare it.
    private func code(_ text: String) -> some View {
        Text(text).font(.system(size: 10, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.8).textSelection(.enabled)
    }

    private var requester: String {
        switch (program, pid) {
        case let (program?, pid?): "\(program) (pid \(pid))"
        case let (program?, nil): program
        case let (nil, pid?): "pid \(pid)"
        default: "an unknown program"
        }
    }
}

/// The words of a button that takes its share of the dialog's width.
private struct WideLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).truncationMode(.middle) }
}

extension View {
    /// The soft page of the app under the panel's content. Its buttons are wide pills.
    fileprivate func sshDialog(_ identifier: String) -> some View {
        buttonStyle(PillButtonStyle(height: 38, wide: true))
            .padding(Theme.space6)
            .frame(width: 440)
            .background(Theme.surface0)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
    }
}

struct SSHPromptView: View {
    @Bindable var model: SSHPromptModel
    private var request: SSHRequest { model.request }

    var body: some View {
        VStack(spacing: Theme.space4) {
            SSHDialogHeader(
                illustration: .sshPrompt, surface: showsSensor ? model.surface : nil,
                title: "Allow SSH signing?", text: question, identifier: "ssh.prompt.title")
            if request.forwarded == true {
                Banner(kind: .warning, text: "This request was forwarded from another machine.")
            }
            SSHRequestCard(
                fingerprint: request.fingerprint, program: request.program, pid: request.pid,
                application: request.application, destination: request.destinationFingerprint)
            if model.touchID == .notRequired { allowButtons } else { touchToAllow }
        }
        .sshDialog("ssh.prompt")
        .task { await model.askForTouchID() }
    }

    private var showsSensor: Bool { model.touchID == .waiting || model.touchID == .stopped }

    private var question: String {
        switch model.touchID {
        case .notRequired: "A program asked UrKey to sign with “\(request.title)”."
        case .waiting: "Touch ID to sign with “\(request.title)”."
        case .stopped: "Touch ID did not finish. Try again to sign with “\(request.title)”."
        case .unavailable: "“\(request.title)” requires Touch ID, which cannot be used right now."
        }
    }

    private var deny: some View {
        Button { model.choose(.deny) } label: { WideLabel("Deny") }
            .buttonStyle(PillButtonStyle(kind: .danger, height: 38, wide: true))
            .keyboardShortcut(.defaultAction)   // Return never allows
            .accessibilityIdentifier("ssh.prompt.deny")
    }

    /// The key requires Touch ID: the finger is the Allow, so there is no button for it.
    @ViewBuilder
    private var touchToAllow: some View {
        if model.touchID != .unavailable {
            VStack(spacing: Theme.space2) {
                Toggle("Allow for 5 minutes", isOn: $model.allowsFiveMinutes)
                    .disabled(!model.canAllowFiveMinutes)
                    .help(model.canAllowFiveMinutes ? "" : "The requesting program is unknown.")
                    .accessibilityIdentifier("ssh.prompt.fiveMinutes")
                if model.canAlwaysAllow, let application = request.application {
                    Toggle(isOn: $model.allowsAlways) { Text("Always allow from \(application.name)").lineLimit(1).truncationMode(.middle) }
                        .accessibilityIdentifier("ssh.prompt.always")
                    if model.allowsAlways {
                        Text("Anything started from \(application.name) can then use this key without Touch ID while UrKey is unlocked. Change it in Settings › SSH.")
                            .font(.caption).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("ssh.prompt.always.note")
                    }
                }
            }
            .toggleStyle(CheckStyle(pill: true))
        }
        HStack(spacing: Theme.space2) {
            deny
            if model.touchID == .stopped {
                Button { Task { await model.askForTouchID() } } label: { WideLabel("Try Touch ID again") }
                    .accessibilityIdentifier("ssh.touchid.retry")
            }
        }
    }

    @ViewBuilder
    private var allowButtons: some View {
        VStack(spacing: Theme.space2) {
            HStack(spacing: Theme.space2) {
                deny
                Button { model.choose(.allowForFiveMinutes) } label: { Text("Allow for 5 minutes") }
                    .buttonStyle(PillButtonStyle(height: 38)).fixedSize()   // whole; the other two share the rest
                    .disabled(!model.canAllowFiveMinutes)
                    .help(model.canAllowFiveMinutes ? "" : "The requesting program is unknown.")
                    .accessibilityIdentifier("ssh.prompt.allow5")
                Button { model.choose(.allow) } label: { WideLabel("Allow") }
                    .accessibilityIdentifier("ssh.prompt.allow")
            }
            if request.offersApproval, let application = request.application {
                Button { model.choose(.alwaysAllowApplication) } label: { WideLabel("Always allow from \(application.name)") }
                    .help("Anything started from \(application.name) can use this key without asking while UrKey is unlocked. Change it in Settings › SSH.")
                    .accessibilityIdentifier("ssh.prompt.always")
            }
        }
    }
}

/// The vault is locked and a program wants an SSH key: one dialog unlocks and allows that request.
struct SSHUnlockView: View {
    private enum Field { case password }

    let model: SSHUnlockModel
    @FocusState private var focus: Field?

    var body: some View {
        @Bindable var lock = model.lock
        VStack(spacing: Theme.space4) {
            SSHDialogHeader(
                illustration: .locked, surface: model.surface, title: "Unlock UrKey for SSH?",
                text: model.surface == nil
                    ? "Your master password unlocks UrKey and allows this one request."
                    : "Touch ID or your master password unlocks UrKey and allows this one request.",
                identifier: "ssh.unlock.title")
            SSHRequestCard(
                program: model.request.program, pid: model.request.pid, application: model.request.application,
                destination: model.request.destinationFingerprint)
            if model.surface == nil, let notice = model.lock.biometricNotice {
                Banner(kind: .warning, text: notice.text)
            }
            VStack(spacing: Theme.space2) {
                PasswordField(
                    title: "Master password", text: $lock.password, focus: $focus, tag: .password,
                    onSubmit: { Task { await model.unlockWithPassword() } }
                )
                .disabled(model.lock.throttle.isThrottled || model.isUnlocking)
                ThrottleNotice(countdown: model.lock.throttle, identifier: "ssh.unlock.throttle")
                if let error = model.lock.error {
                    Banner(kind: .error, text: error.message).accessibilityIdentifier("ssh.unlock.error")
                }
            }
            VStack(spacing: Theme.space2) {
                HStack(spacing: Theme.space2) {
                    Button { model.cancel() } label: { WideLabel("Cancel") }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("ssh.unlock.cancel")
                    Button { Task { await model.unlockWithPassword() } } label: {
                        WideLabel(model.isUnlocking ? "Unlocking…" : "Unlock and allow")
                    }
                    .buttonStyle(PillButtonStyle(kind: .accent, height: 38, wide: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.lock.password.isEmpty || model.isUnlocking || model.lock.throttle.isThrottled)
                    .accessibilityIdentifier("ssh.unlock.unlock")
                }
                if model.surface != nil, !model.isAskingForTouchID, !model.isUnlocking {
                    Button { model.askForTouchID() } label: { WideLabel("Try Touch ID again") }
                        .accessibilityIdentifier("ssh.touchid.retry")
                }
            }
        }
        .sshDialog("ssh.unlock")
        .onAppear { focus = .password }
        .task { await model.appeared() }
    }
}
#endif
