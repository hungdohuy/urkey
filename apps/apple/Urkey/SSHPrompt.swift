#if os(macOS)
import AppKit
import Darwin
import LocalAuthentication
import SwiftUI
import UrkeyKit

// The per-use SSH confirmation prompt, Touch ID check and process lookup (R-SSH-5, R-SSH-7;
// ADR 0023, docs/architecture/ssh-confirm.md §5). The program name is a hint, never "verified".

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

/// Touch ID as a presence check. No biometrics available means "not verified", so the use is denied.
struct TouchIDCheck: PresenceCheck {
    func verify(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)) ?? false
    }
}

/// Shows the prompt panel. Requests queue: one panel at a time. A cancelled request (timeout or
/// lock) closes its panel and answers deny.
struct PanelSSHPrompter: SSHPrompter {
    func ask(_ request: SSHRequest) async -> SSHAnswer {
        await SSHPromptCoordinator.shared.ask(request)
    }
}

@MainActor
final class SSHPromptCoordinator {
    static let shared = SSHPromptCoordinator()

    private final class Pending: @unchecked Sendable {   // touched on the main actor only
        let request: SSHRequest
        var continuation: CheckedContinuation<SSHAnswer, Never>?
        init(_ request: SSHRequest) { self.request = request }
    }

    private var queue: [Pending] = []
    private var panel: NSPanel?

    func ask(_ request: SSHRequest) async -> SSHAnswer {
        let pending = Pending(request)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<SSHAnswer, Never>) in
                pending.continuation = continuation
                queue.append(pending)
                showNextIfIdle()
            }
        } onCancel: {
            Task { @MainActor in SSHPromptCoordinator.shared.finish(pending, .deny) }
        }
    }

    private func finish(_ pending: Pending, _ answer: SSHAnswer) {
        guard let continuation = pending.continuation else { return }
        pending.continuation = nil
        let wasCurrent = queue.first === pending
        queue.removeAll { $0 === pending }
        continuation.resume(returning: answer)
        if wasCurrent {
            panel?.orderOut(nil)
            panel = nil
            showNextIfIdle()
        }
    }

    private func showNextIfIdle() {
        guard panel == nil, let next = queue.first else { return }
        let view = SSHPromptView(request: next.request) { [weak self] answer in self?.finish(next, answer) }
        let host = NSHostingController(rootView: view)
        // Non-activating: it must not take typing focus away from the terminal that asked.
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 300),
            styleMask: [.titled, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "UrKey"
        panel.contentViewController = host
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.center()
        panel.orderFrontRegardless()
        panel.makeKey()
        self.panel = panel
    }
}

struct SSHPromptView: View {
    let request: SSHRequest
    let answer: (SSHAnswer) -> Void

    private var note: String {
        request.application == nil
            ? "The program name is not verified. UrKey could not check which app started it, so it asks each time."
            : "UrKey checked the application's signature. The program name is not verified."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack(spacing: Theme.space3) {
                Illustration(.sshPrompt, size: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Allow SSH signing?").font(.headline).accessibilityIdentifier("ssh.prompt.title")
                    Text("A program asked UrKey to sign with “\(request.title)”.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            LabeledContent("Key") {
                Text(request.fingerprint).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
            LabeledContent("Requested by") {
                Text(requester).font(.callout).lineLimit(2).truncationMode(.middle)
            }
            if let application = request.application {
                LabeledContent("Started from") {
                    Text(application.name).font(.callout).lineLimit(1).truncationMode(.middle)
                        .help(application.path)
                        .accessibilityIdentifier("ssh.prompt.application")
                }
            }
            if let destination = request.destinationFingerprint {
                LabeledContent("Server key") {
                    Text(destination).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }
            }
            if request.forwarded == true {
                Banner(kind: .warning, text: "This request was forwarded from another machine.")
            }
            Text(note)
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Deny") { answer(.deny) }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("ssh.prompt.deny")
                Spacer()
                Button("Allow for 5 minutes") { answer(.allowForFiveMinutes) }
                    .disabled(request.program == nil)
                    .help(request.program == nil ? "The requesting program is unknown." : "")
                    .accessibilityIdentifier("ssh.prompt.allow5")
                Button("Allow") { answer(.allow) }
                    .accessibilityIdentifier("ssh.prompt.allow")
            }
            if request.offersApproval, let application = request.application {
                Divider()
                Button { answer(.alwaysAllowApplication) } label: {
                    Text("Always allow from \(application.name)").lineLimit(1).truncationMode(.middle)
                }
                .help("Anything started from \(application.name) can use this key without asking while UrKey is unlocked. Change it in Settings › SSH.")
                .accessibilityIdentifier("ssh.prompt.always")
            }
        }
        .padding(Theme.space4)
        .frame(width: 420)
        // A system material under the panel's content: no opaque fill, vibrancy for the text styles.
        .background(.regularMaterial)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ssh.prompt")
    }

    private var requester: String {
        switch (request.program, request.pid) {
        case let (program?, pid?): "\(program) (pid \(pid))"
        case let (program?, nil): program
        case let (nil, pid?): "pid \(pid)"
        default: "an unknown program"
        }
    }
}
#endif
