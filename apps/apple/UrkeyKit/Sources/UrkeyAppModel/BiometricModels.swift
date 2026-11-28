import Foundation
import Observation
import UrkeyKit

/// What a screen says after a biometric attempt did not open the vault (biometric-unlock.md §3.4).
/// The texts never say which check failed (crypto §10); the "changed" text is driven only by the
/// Keychain result.
public enum BiometricNotice: Sendable, Equatable {
    /// The wrap is dead or failed, whatever the cause: one text for all of them.
    case passwordNeeded
    /// Enrolment changed or the passcode was removed; the setting is now off (Q-N5-2).
    case biometryChanged
    /// The system locked biometry after too many failures.
    case lockedOut

    public var text: String {
        switch self {
        case .passwordNeeded: "Enter your master password."
        case .biometryChanged:
            "Touch ID / Face ID changed. Unlock with your password, then turn it on again in Settings."
        case .lockedOut: "Biometrics are locked. Enter your master password."
        }
    }

    /// The notice for an outcome that did not unlock and is not a plain cancel.
    static func of(_ outcome: BiometricUnlockOutcome) -> BiometricNotice? {
        switch outcome {
        case .passwordNeeded: .passwordNeeded
        case .biometryChanged: .biometryChanged
        case .lockedOut: .lockedOut
        case .unlocked, .cancelled, .unavailable: nil
        }
    }
}

extension BiometricKind {
    /// "Touch ID" or "Face ID", for buttons and the Settings row.
    public var displayName: String {
        switch self {
        case .touchID: "Touch ID"
        case .faceID: "Face ID"
        }
    }
}

/// The "Enter your master password" step (biometric-unlock.md §4): used to turn biometric unlock on
/// and whenever a guarded operation (export, a new Recovery Key, revoking a device) finds a
/// biometric session. Like every password field here, the text is turned into `SecretBytes` and the
/// field emptied before anything is awaited, whether the attempt works or not.
@MainActor
@Observable
public final class PasswordConfirmModel {
    public enum Purpose: Sendable, Equatable {
        case enableBiometricUnlock
        /// Upgrade a biometric session to a password session, then run the operation again.
        case stepUp
    }

    public var password = ""
    public let purpose: Purpose
    public private(set) var isBusy = false
    /// `couldNotUnlock` for a wrong password; nothing was stored or changed.
    public private(set) var error: UrkeyError?
    /// True once the password was accepted and the follow-up ran.
    public private(set) var isDone = false
    public private(set) var isCancelled = false

    /// The wait after too many wrong passwords (ADR 0025).
    public let throttle: ThrottleCountdown

    private unowned let app: AppModel
    private let perform: @MainActor (SecretBytes) async throws -> Void
    private let finished: @MainActor () async -> Void

    init(
        app: AppModel, purpose: Purpose,
        perform: @escaping @MainActor (SecretBytes) async throws -> Void,
        finished: @escaping @MainActor () async -> Void = {}
    ) {
        self.app = app
        throttle = ThrottleCountdown(clock: app.clock) { [unowned app] in await app.unlockThrottleSeconds() }
        self.purpose = purpose
        self.perform = perform
        self.finished = finished
    }

    public func confirm() async {
        guard !isBusy, !isDone, !throttle.isThrottled else { return }
        let secret = SecretBytes(utf8: password)
        password = ""
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            try await perform(secret)
        } catch UrkeyError.throttled(let seconds) {
            return throttle.start(seconds: seconds)
        } catch let failure as UrkeyError {
            error = failure
            if failure == .couldNotUnlock {
                await throttle.refresh()
                if throttle.isThrottled { error = nil }
            }
            return
        } catch {
            return self.error = .invalid("unexpected")
        }
        await app.refreshSessionKind()
        isDone = true
        await finished()
    }

    /// The user closed the sheet: nothing changes, the field is emptied.
    public func cancel() {
        password = ""
        isCancelled = true
        throttle.stop()
    }
}

/// What a guarded operation produced after the user confirmed the password (the first call had
/// stopped with `passwordRequired`).
public enum PromptResult {
    case export(String)
    case kit(KitModel)
}
