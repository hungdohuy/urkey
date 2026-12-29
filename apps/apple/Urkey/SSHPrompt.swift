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
/// do not come to the front.
@MainActor
private func showPanel(_ view: some View) -> NSPanel {
    let panel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 420, height: 300),
        styleMask: [.titled, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
    panel.title = "UrKey"
    panel.contentViewController = NSHostingController(rootView: view)
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.center()
    panel.orderFrontRegardless()
    panel.makeKey()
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
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
            session[kCGSessionOnConsoleKey as String] as? Bool == true
        else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool != true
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

/// Apple's embedded Touch ID view of `surface`.
private struct TouchIDView: NSViewRepresentable {
    let surface: BiometricSurface
    func makeNSView(context: Context) -> NSView { surface.view }
    func updateNSView(_ view: NSView, context: Context) {}
}

/// The sensor's picture with what a touch does, or a button to ask again.
private struct TouchIDRow: View {
    let surface: BiometricSurface
    let isWaiting: Bool
    let words: String
    let retry: () -> Void

    var body: some View {
        HStack(spacing: Theme.space3) {
            TouchIDView(surface: surface).id(ObjectIdentifier(surface)).frame(width: 64, height: 64)   // the view's own size
                .accessibilityHidden(true)
            if isWaiting {
                Text(words).font(.callout.weight(.medium)).accessibilityIdentifier("ssh.touchid.words")
            } else {
                Button("Try Touch ID again", action: retry).accessibilityIdentifier("ssh.touchid.retry")
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.space2)
        .background(Color.adaptive(ThemeHex.surface1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Who asks: the same lines in both dialogs.
private struct SSHRequesterRows: View {
    let program: String?
    let pid: UInt32?
    let application: SSHApplication?
    let destination: String?

    var body: some View {
        LabeledContent("Requested by") {
            Text(requester).font(.callout).lineLimit(2).truncationMode(.middle)
        }
        if let application {
            LabeledContent("Started from") {
                Text(application.name).font(.callout).lineLimit(1).truncationMode(.middle)
                    .help(application.path)
                    .accessibilityIdentifier("ssh.prompt.application")
            }
        }
        if let destination {
            LabeledContent("Server key") {
                Text(destination).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        }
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

/// What of it was checked.
private struct SSHRequesterNote: View {
    let application: SSHApplication?

    var body: some View {
        Text(application == nil
            ? "The program name is not verified. UrKey could not check which app started it, so it asks each time."
            : "UrKey checked the application's signature. The program name is not verified.")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct SSHDialogTitle: View {
    let illustration: Illustration.Kind
    let title: String
    let text: String
    let identifier: String

    var body: some View {
        HStack(spacing: Theme.space3) {
            Illustration(illustration, size: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).accessibilityIdentifier(identifier)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension View {
    /// A system material under the panel's content: no opaque fill, vibrancy for the text styles.
    fileprivate func sshDialog(_ identifier: String) -> some View {
        padding(Theme.space4)
            .frame(width: 420)
            .background(.regularMaterial)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
    }
}

struct SSHPromptView: View {
    @Bindable var model: SSHPromptModel
    private var request: SSHRequest { model.request }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            SSHDialogTitle(
                illustration: .sshPrompt, title: "Allow SSH signing?",
                text: "A program asked UrKey to sign with “\(request.title)”.", identifier: "ssh.prompt.title")
            LabeledContent("Key") {
                Text(request.fingerprint).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
            SSHRequesterRows(
                program: request.program, pid: request.pid, application: request.application,
                destination: request.destinationFingerprint)
            if request.forwarded == true {
                Banner(kind: .warning, text: "This request was forwarded from another machine.")
            }
            SSHRequesterNote(application: request.application)
            if model.touchID == .notRequired { allowButtons } else { touchToAllow }
        }
        .sshDialog("ssh.prompt")
        .task { await model.askForTouchID() }
    }

    private var deny: some View {
        Button("Deny") { model.choose(.deny) }
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("ssh.prompt.deny")
    }

    /// The key requires Touch ID: the finger is the Allow, so there is no button for it.
    @ViewBuilder
    private var touchToAllow: some View {
        if model.touchID == .unavailable {
            Banner(kind: .warning, text: "This key requires Touch ID, which cannot be used right now.")
        } else {
            TouchIDRow(surface: model.surface, isWaiting: model.touchID == .waiting, words: "Touch ID to allow") {
                Task { await model.askForTouchID() }
            }
        }
        HStack {
            deny
            Spacer()
            if model.touchID != .unavailable {
                Toggle("Allow for 5 minutes", isOn: $model.allowsFiveMinutes)
                    .disabled(!model.canAllowFiveMinutes)
                    .help(model.canAllowFiveMinutes ? "" : "The requesting program is unknown.")
                    .accessibilityIdentifier("ssh.prompt.fiveMinutes")
            }
        }
    }

    @ViewBuilder
    private var allowButtons: some View {
        HStack {
            deny
            Spacer()
            Button("Allow for 5 minutes") { model.choose(.allowForFiveMinutes) }
                .disabled(!model.canAllowFiveMinutes)
                .help(model.canAllowFiveMinutes ? "" : "The requesting program is unknown.")
                .accessibilityIdentifier("ssh.prompt.allow5")
            Button("Allow") { model.choose(.allow) }
                .accessibilityIdentifier("ssh.prompt.allow")
        }
        if request.offersApproval, let application = request.application {
            Divider()
            Button { model.choose(.alwaysAllowApplication) } label: {
                Text("Always allow from \(application.name)").lineLimit(1).truncationMode(.middle)
            }
            .help("Anything started from \(application.name) can use this key without asking while UrKey is unlocked. Change it in Settings › SSH.")
            .accessibilityIdentifier("ssh.prompt.always")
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
        VStack(alignment: .leading, spacing: Theme.space3) {
            SSHDialogTitle(
                illustration: .locked, title: "Unlock UrKey for SSH?",
                text: "A program wants to use an SSH key. Unlocking also allows this one request.",
                identifier: "ssh.unlock.title")
            SSHRequesterRows(
                program: model.request.program, pid: model.request.pid, application: model.request.application,
                destination: model.request.destinationFingerprint)
            SSHRequesterNote(application: model.request.application)
            if let surface = model.surface {
                TouchIDRow(surface: surface, isWaiting: model.isAskingForTouchID, words: "Touch ID to unlock and allow") {
                    model.askForTouchID()
                }
            } else if let notice = model.lock.biometricNotice {
                Banner(kind: .warning, text: notice.text)
            }
            PasswordField(
                title: "Master password", text: $lock.password, focus: $focus, tag: .password,
                onSubmit: { Task { await model.unlockWithPassword() } }
            )
            .disabled(model.lock.throttle.isThrottled || model.isUnlocking)
            ThrottleNotice(countdown: model.lock.throttle, identifier: "ssh.unlock.throttle")
            if let error = model.lock.error {
                Banner(kind: .error, text: error.message).accessibilityIdentifier("ssh.unlock.error")
            }
            HStack {
                Button("Cancel") { model.cancel() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("ssh.unlock.cancel")
                Spacer()
                Button(model.isUnlocking ? "Unlocking…" : "Unlock and allow") { Task { await model.unlockWithPassword() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.lock.password.isEmpty || model.isUnlocking || model.lock.throttle.isThrottled)
                    .accessibilityIdentifier("ssh.unlock.unlock")
            }
        }
        .sshDialog("ssh.unlock")
        .onAppear { focus = .password }
        .task { await model.appeared() }
    }
}
#endif
