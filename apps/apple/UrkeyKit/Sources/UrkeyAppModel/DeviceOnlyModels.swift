import Foundation
import Observation
import UrkeyKit

/// "Forgot your password?" of a vault that lives on this device only (ADR 0027 §7): the Recovery Key
/// opens the vault's own recovery envelope, then the user chooses a new master password and gets a
/// new Emergency Kit. No email, no server, and nothing is removed at any step.
@MainActor
@Observable
public final class DeviceRecoveryModel {
    public enum Step: Sendable, Equatable { case recoveryKey, newPassword }

    public private(set) var step: Step = .recoveryKey
    public var recoveryKeyText = ""
    public var newPassword = ""
    public var confirmNewPassword = ""
    public private(set) var isBusy = false
    public private(set) var problem: FormProblem?
    public private(set) var error: UrkeyError?

    private unowned let app: AppModel
    private let session: any VaultSessionProviding
    private var attempt: (any RecoveryAttempting)?
    private let ended: @MainActor () -> Void

    init(app: AppModel, session: any VaultSessionProviding, ended: @escaping @MainActor () -> Void) {
        self.app = app
        self.session = session
        self.ended = ended
    }

    public func submitRecoveryKey() async {
        guard !isBusy else { return }
        problem = recoveryKeyText.trimmingCharacters(in: .whitespaces).isEmpty ? .recoveryKeyMissing : nil
        guard problem == nil else { return }
        let key = SecretBytes(utf8: recoveryKeyText)
        recoveryKeyText = ""
        await run {
            self.attempt = try await self.session.beginRecoveryHere(recoveryKeyText: key)
            self.step = .newPassword
        }
    }

    public func finish() async {
        guard !isBusy, let attempt else { return }
        problem = OnboardingModel.validateNewPassword(newPassword, confirmNewPassword)
        guard problem == nil else { return }
        let secret = SecretBytes(utf8: newPassword)
        newPassword = ""
        confirmNewPassword = ""
        await run {
            let done = try await attempt.finish(newPassword: secret)
            self.attempt = nil
            self.ended()
            self.app.completeSetup(session: done.session, kit: done.kit)
        }
    }

    /// Back to the lock screen; the vault is as it was.
    public func cancel() async {
        guard !isBusy else { return }
        recoveryKeyText = ""
        newPassword = ""
        confirmNewPassword = ""
        await attempt?.cancel()
        attempt = nil
        ended()
    }

    private func run(_ work: @MainActor () async throws -> Void) async {
        isBusy = true
        error = nil
        defer { isBusy = false }
        do { try await work() } catch let failure as UrkeyError { error = failure } catch { self.error = .invalid("unexpected") }
    }
}

/// Deleting a device-only vault destroys its only copy, so the word has to be typed.
public enum VaultDeletion {
    public static let word = "DELETE"

    public static func matches(_ typed: String) -> Bool {
        typed.trimmingCharacters(in: .whitespaces).uppercased() == word
    }
}
