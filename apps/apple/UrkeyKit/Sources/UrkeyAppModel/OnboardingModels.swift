import Foundation
import Observation
import UrkeyKit

/// Why a form was not submitted: checked on the device, before anything is sent.
public enum FormProblem: Sendable, Equatable {
    case emailMissing
    case passwordTooShort
    case passwordsDoNotMatch
    case secretKeyInvalid
    case recoveryKeyMissing
    case deviceNameMissing
    case setupCodeInvalid
    case serverInvalid
}

/// What is known about the server address in the form.
public enum ServerCheck: Sendable, Equatable {
    case unchecked, checking, found
    /// The text is not an address UrKey can use.
    case badAddress
    case failed(UrkeyError)
}

/// The welcome screen and the create, sign-in and recovery flows (screens.md §3.1 to §3.5).
///
/// Every secret the user types is a `String` only while it is in a text field: `submit` turns it into
/// `SecretBytes` and empties the field before anything is awaited, whether the attempt succeeds or
/// not, so no password or key stays in this model.
@MainActor
@Observable
public final class OnboardingModel {
    public enum Step: Sendable, Equatable {
        case welcome, create, signIn, recoverKey, recoverNewPassword
        /// A vault on this device only (ADR 0027 §7).
        case createDeviceOnly
    }

    public private(set) var step: Step = .welcome
    public var email = ""
    public var password = ""
    public var confirmPassword = ""
    public var secretKeyText = ""
    public var recoveryKeyText = ""
    public var newPassword = ""
    public var confirmNewPassword = ""
    public var deviceName: String
    /// Whether the user turned on "Use my own server" (self-hosting, ADR 0018). Off means the server this app
    /// was built for, which the forms do not name.
    public var usesOwnServer = false { didSet { if !usesOwnServer { server = "" } } }
    /// The user's own server, as typed.
    public var server = "" { didSet { if server != oldValue { serverCheck = .unchecked } } }
    public private(set) var serverCheck: ServerCheck = .unchecked
    /// The one-time setup code from the server's administrator (ADR 0027 §4). Like a password, it
    /// becomes `SecretBytes` and is emptied when the form is submitted.
    public var setupCode = ""
    /// Whether the create form asks for a setup code (the user chose "Use a setup code").
    public private(set) var usesSetupCode = false
    /// What the server said about account creation; `nil` until asked. Only `open` offers
    /// "Create an account" without a code.
    public private(set) var accountCreation: AccountCreation?

    public private(set) var isBusy = false
    public private(set) var problem: FormProblem?
    public private(set) var error: UrkeyError?

    private unowned let app: AppModel
    private var recovery: (any RecoveryAttempting)?

    /// The master password policy (crypto §3.1): at least 10 characters.
    public static let minimumPasswordLength = 10

    public init(app: AppModel, deviceName: String = "My Mac") {
        self.app = app
        self.deviceName = deviceName
    }

    public func go(to step: Step) {
        guard !isBusy else { return }
        if step != .create { setupCode = "" }
        self.step = step
        problem = nil
        error = nil
    }

    /// Opens the create form, with or without the setup-code field.
    public func startCreate(withSetupCode: Bool) {
        guard !isBusy else { return }
        usesSetupCode = withSetupCode
        go(to: .create)
    }

    /// Asks the server how it creates accounts (welcome screen).
    public func refreshServerInfo() async {
        accountCreation = await app.accounts.accountCreation(origin: origin)
    }

    /// Checks the typed address when the user leaves the field, before any secret is typed. The create
    /// form then asks for a setup code only if that server wants one.
    public func checkServer() async {
        guard !isBusy, serverCheck != .found, serverCheck != .checking else { return }
        let typed = server
        guard !serverIsEmpty else {
            await refreshServerInfo()
            if server == typed, step == .create, let accountCreation { useSetupCode(for: accountCreation) }
            return
        }
        guard let origin else { return serverCheck = .badAddress }
        serverCheck = .checking
        let result: Result<AccountCreation, any Error>
        do { result = .success(try await app.accounts.checkServer(origin: origin)) } catch { result = .failure(error) }
        guard server == typed else { return }   // edited meanwhile
        switch result {
        case .success(let creation): found(creation)
        case .failure(let error): serverCheck = .failed(error as? UrkeyError ?? .network)
        }
    }

    private func found(_ creation: AccountCreation) {
        serverCheck = .found
        accountCreation = creation
        if step == .create { useSetupCode(for: creation) }
    }

    private func useSetupCode(for creation: AccountCreation) {
        usesSetupCode = creation == .setupCode
        if !usesSetupCode { setupCode = "" }
    }

    /// The last step before anything is sent to an address that was typed: it must be an UrKey server.
    private func confirmServer(_ origin: String?) async throws {
        guard let origin, serverCheck != .found else { return }
        found(try await app.accounts.checkServer(origin: origin))
    }

    /// A setup code has 26 letters and digits once spaces and dashes are dropped.
    public var setupCodeLooksValid: Bool {
        let c = setupCode.filter { !$0.isWhitespace && $0 != "-" }.uppercased()
        return c.count == 26 && c.allSatisfy { ("A"..."Z").contains($0) || ("2"..."7").contains($0) }
    }

    /// Live feedback while typing the Secret Key (the check character is verified by the core).
    public var secretKeyLooksValid: Bool { app.tools.isValidSecretKey(secretKeyText) }

    // MARK: create

    public func create() async {
        guard !isBusy else { return }
        problem = validateServerEmailAndDevice()
        if problem == nil && usesSetupCode && !setupCodeLooksValid { problem = .setupCodeInvalid }
        if problem == nil { problem = Self.validateNewPassword(password, confirmPassword) }
        guard problem == nil else { return }
        let secret = SecretBytes(utf8: password)
        let code = usesSetupCode ? SecretBytes(utf8: setupCode) : nil
        clearPasswords()
        setupCode = ""
        let origin = origin
        await run {
            try await self.confirmServer(origin)
            if self.usesSetupCode && code == nil { return self.problem = .setupCodeInvalid }
            let created = try await self.app.accounts.createAccount(
                email: self.email, password: secret, deviceName: self.deviceName, origin: origin, setupCode: code)
            self.app.completeSetup(session: created.session, kit: created.kit)
        }
    }

    // MARK: this device only (ADR 0027 §7)

    /// Creates a vault that lives on this device only: a master password, no email, no server.
    public func createDeviceOnly() async {
        guard !isBusy else { return }
        problem = Self.validateNewPassword(password, confirmPassword)
        guard problem == nil else { return }
        let secret = SecretBytes(utf8: password)
        clearPasswords()
        await run {
            let created = try await self.app.accounts.createDeviceOnlyVault(password: secret, deviceName: self.deviceName)
            self.app.completeSetup(session: created.session, kit: created.kit)
        }
    }

    /// A vault is saved on this device but could not be read: nothing else is offered until it can be
    /// read again or the user deletes it.
    public var hasUnreadableVault: Bool { app.launchError != nil }

    public func retryUnreadableVault() async { await app.retryLaunch() }

    public func discardUnreadableVault() async { await run { try await self.app.discardUnreadableVault() } }

    // MARK: sign in

    public func signIn() async {
        guard !isBusy else { return }
        problem = validateServerEmailAndDevice()
        if problem == nil && !secretKeyLooksValid { problem = .secretKeyInvalid }
        guard problem == nil else { return }
        let pw = SecretBytes(utf8: password)
        let key = SecretBytes(utf8: secretKeyText)
        clearPasswords()
        secretKeyText = ""
        let origin = origin
        await run {
            try await self.confirmServer(origin)
            let session = try await self.app.accounts.signIn(
                email: self.email, password: pw, secretKeyText: key, deviceName: self.deviceName, origin: origin)
            await self.app.completeSignIn(session: session)
        }
    }

    // MARK: recovery

    /// Step 1: proves the Recovery Key and opens the recovery envelope.
    public func beginRecovery() async {
        app.quickFill?.removeAll()   // recovery replaces the account: nothing of the old one stays registered
        guard !isBusy else { return }
        problem = validateServerEmailAndDevice()
        if problem == nil && recoveryKeyText.trimmingCharacters(in: .whitespaces).isEmpty { problem = .recoveryKeyMissing }
        guard problem == nil else { return }
        let key = SecretBytes(utf8: recoveryKeyText)
        recoveryKeyText = ""
        let origin = origin
        await run {
            try await self.confirmServer(origin)
            self.recovery = try await self.app.accounts.beginRecovery(
                email: self.email, recoveryKeyText: key, deviceName: self.deviceName, origin: origin)
            self.step = .recoverNewPassword
        }
    }

    /// Step 2: the new master password. Signs every other device out.
    public func finishRecovery() async {
        guard !isBusy, let recovery else { return }
        problem = Self.validateNewPassword(newPassword, confirmNewPassword)
        guard problem == nil else { return }
        let secret = SecretBytes(utf8: newPassword)
        newPassword = ""
        confirmNewPassword = ""
        await run {
            let done = try await recovery.finish(newPassword: secret)
            self.recovery = nil
            self.app.completeSetup(session: done.session, kit: done.kit)
        }
    }

    /// Gives up a recovery that has not finished; the server is unchanged.
    public func cancelRecovery() async {
        let attempt = recovery
        recovery = nil
        newPassword = ""
        confirmNewPassword = ""
        await attempt?.cancel()
        step = .welcome
    }

    // MARK: helpers

    private var serverIsEmpty: Bool { server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// `nil` for the built-in server, and for text that is no address (the forms refuse that one).
    private var origin: String? { ServerAddress.normalized(server) }

    private func validateServerEmailAndDevice() -> FormProblem? {
        if (usesOwnServer || !serverIsEmpty) && origin == nil { return .serverInvalid }
        if email.trimmingCharacters(in: .whitespaces).isEmpty { return .emailMissing }
        if deviceName.trimmingCharacters(in: .whitespaces).isEmpty { return .deviceNameMissing }
        return nil
    }

    static func validateNewPassword(_ password: String, _ confirmation: String) -> FormProblem? {
        if password.count < minimumPasswordLength { return .passwordTooShort }
        if password != confirmation { return .passwordsDoNotMatch }
        return nil
    }

    private func clearPasswords() {
        password = ""
        confirmPassword = ""
    }

    private func run(_ work: @MainActor () async throws -> Void) async {
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            try await work()
            // Set up: the screens go on without this model. If the vault is removed later, start at Welcome
            // again, not at the form used last.
            if app.phase != .welcome { step = .welcome }
        } catch let failure as UrkeyError {
            error = failure
        } catch {
            self.error = .invalid("unexpected")
        }
    }
}

/// The Emergency Kit screen (screens.md §3.2): shown once, then confirmed by typing the last four
/// characters of the Recovery Key (R-ACC-2). The texts are dropped when the step ends.
@MainActor
@Observable
public final class KitModel {
    public private(set) var secretKeyText: String
    public private(set) var recoveryKeyText: String
    public var confirmationInput = ""
    public private(set) var confirmationWrong = false
    public private(set) var error: UrkeyError?

    private unowned let app: AppModel
    private let session: any VaultSessionProviding
    /// True for a new account or a recovery (continue into the app); false when a Settings change
    /// shows a replacement secret (stay where you are).
    private let startsApp: Bool

    init(app: AppModel, session: any VaultSessionProviding, kit: EmergencyKit, startsApp: Bool = true) {
        self.app = app
        self.session = session
        self.secretKeyText = kit.secretKeyText
        self.recoveryKeyText = kit.recoveryKeyText
        self.startsApp = startsApp
    }

    /// True once the texts were dropped (confirmed or cancelled): a Settings sheet closes itself.
    public var isDiscarded: Bool { secretKeyText.isEmpty && recoveryKeyText.isEmpty }

    /// The kit belongs to a vault on this device only (its words differ: there is no sign-in).
    public var isDeviceOnly: Bool { session.isDeviceOnly }

    /// Whether this kit shows a Recovery Key to confirm (otherwise a Secret Key).
    public var confirmsRecoveryKey: Bool { !recoveryKeyText.isEmpty }

    /// Checks the last four characters (hyphens and case ignored) and continues into the app.
    public func confirm() async {
        let wanted = Self.lastFour(confirmsRecoveryKey ? recoveryKeyText : secretKeyText)
        guard !wanted.isEmpty, Self.lastFour(confirmationInput) == wanted else {
            confirmationWrong = true
            return
        }
        confirmationWrong = false
        do {
            try await session.confirmKit()
        } catch let failure as UrkeyError {
            return error = failure
        } catch {
            return self.error = .invalid("unexpected")
        }
        discard()
        if startsApp { await app.kitConfirmed() }
    }

    /// Drops the texts from memory as far as a Swift `String` allows.
    func discard() {
        secretKeyText = ""
        recoveryKeyText = ""
        confirmationInput = ""
    }

    static func lastFour(_ text: String) -> String {
        String(text.filter { $0 != "-" && !$0.isWhitespace }.uppercased().suffix(4))
    }
}

/// The lock screen (screens.md §3.4).
@MainActor
@Observable
public final class LockModel {
    public var password = ""
    public var secretKeyText = ""
    public private(set) var isBusy = false
    public private(set) var error: UrkeyError?
    /// The biometric to offer ("Unlock with Touch ID"), or `nil` while it cannot be used: setting
    /// off, expired, restarted, locked out, a vault-key change waiting. Set by `refreshBiometrics`.
    public private(set) var biometricOption: BiometricKind?
    /// Why biometrics did not open the vault, when that is worth saying (never after a cancel).
    public private(set) var biometricNotice: BiometricNotice?

    /// The wait after too many wrong passwords (ADR 0025). Biometric unlock is not affected by it.
    public let throttle: ThrottleCountdown

    private unowned let app: AppModel
    /// The dialog of a waiting SSH request uses this model: an unlock here also allows that request (ADR 0030).
    private let forSSH: Bool

    private let isMenuBar: Bool

    public convenience init(app: AppModel) { self.init(app: app, forSSH: false) }

    init(app: AppModel, forSSH: Bool = false, isMenuBar: Bool = false) {
        self.app = app
        self.forSSH = forSSH
        self.isMenuBar = isMenuBar
        throttle = ThrottleCountdown(clock: app.clock) { [unowned app] in await app.unlockThrottleSeconds() }
    }

    /// Why the app is locked, for the line under the logo.
    public var reason: LockReason? {
        if case .locked(let reason) = app.phase { return reason }
        return nil
    }

    /// The vault lives on this device only (ADR 0027 §7).
    public var isDeviceOnly: Bool { app.isDeviceOnly }

    /// The Recovery Key steps of a device-only vault, while they are shown in place of the lock screen.
    public private(set) var recovery: DeviceRecoveryModel?

    public func beginDeviceRecovery() {
        guard isDeviceOnly, !isBusy, recovery == nil, let session = app.session else { return }
        password = ""
        error = nil
        recovery = DeviceRecoveryModel(app: app, session: session) { [weak self] in self?.recovery = nil }
    }

    /// Deletes a device-only vault from the lock screen, after the user typed the word: the way out when
    /// both the master password and the Recovery Key are lost.
    public func deleteVault(typed: String) async {
        guard isDeviceOnly, VaultDeletion.matches(typed) else { return }
        recovery = nil
        do { try await app.removeLocalAccount() } catch let failure as UrkeyError { error = failure } catch { self.error = .invalid("unexpected") }
    }

    /// Another device rotated the Secret Key: it must be typed from the new Emergency Kit first.
    public var needsNewSecretKey: Bool { app.needsNewSecretKey }

    public func unlock() async {
        if surface == nil { await asking?.value }   // a sensor that was just stopped ends first
        guard !isBusy, !throttle.isThrottled else { return }
        let secret = SecretBytes(utf8: password)
        password = ""
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            try await app.unlock(password: secret, forSSH: forSSH)
        } catch UrkeyError.throttled(let seconds) {
            throttle.start(seconds: seconds)
        } catch let failure as UrkeyError {
            error = failure
            if failure == .couldNotUnlock {
                await throttle.refresh()
                if throttle.isThrottled { error = nil }
            }
        } catch {
            self.error = .invalid("unexpected")
        }
    }

    // MARK: biometric unlock (biometric-unlock.md §5)

    /// Whether the vault is open in a biometric session (set after a successful biometric unlock).
    public var isVaultOnly: Bool { app.isVaultOnly }

    /// Asks the session whether to offer biometrics. A dead wrap is deleted by this check, so no
    /// doomed prompt is ever shown.
    public func refreshBiometrics() async {
        biometricOption = needsNewSecretKey ? nil : await app.biometricOption()
    }

    /// The lock screen appeared: refresh the option, then prompt **once** per lock. Not after a
    /// vault-key change elsewhere, not when a new Secret Key is needed, and never again after a
    /// cancel (the prompt budget is spent the first time).
    public func appeared() async {
        await throttle.refresh()
        await refreshBiometrics()
        // Never a second question while an SSH request's dialog already asks for the finger.
        guard biometricOption != nil, !needsNewSecretKey, reason != .keysChanged, app.sshUnlock.current == nil,
            app.consumeAutoPrompt()
        else { return }
        await unlockWithBiometrics()
    }

    /// The button or the auto-prompt. A cancel shows nothing and keeps the password field; every
    /// other outcome that did not unlock hides the button and says why.
    public func unlockWithBiometrics() async { await unlockWithBiometrics(on: nil) }

    /// `surface`: ask inside our own dialog instead of a system window.
    func unlockWithBiometrics(on surface: BiometricSurface?) async {
        guard !isBusy, biometricOption != nil else { return }
        isBusy = true
        error = nil
        biometricNotice = nil
        defer { isBusy = false }
        do {
            let outcome = try await app.unlockWithBiometrics(on: surface, forSSH: forSSH)
            switch outcome {
            case .unlocked, .cancelled: break
            case .passwordNeeded, .biometryChanged, .lockedOut, .unavailable:
                biometricOption = nil
                biometricNotice = BiometricNotice.of(outcome)
            }
        } catch let failure as UrkeyError {
            error = failure
        } catch {
            self.error = .invalid("unexpected")
        }
    }

    // MARK: Touch ID inside our own window (Mac, biometric-unlock.md §5)

    // While the lock screen or the menu bar panel is in front, the sensor waits: no click, no system window. That is
    // also so right after "Lock": Touch ID needs a deliberate touch, unlike Face ID, which would see the same face.

    /// Show the fingerprint in place of the password field.
    public private(set) var asksForTouchID = false
    /// False until the first check: neither of the two is shown before that.
    public private(set) var isPrepared = false
    /// The question ended by itself (finger not recognised, cancelled by the system): offer to ask again.
    public private(set) var needsRetry = false
    /// Where the finger is asked for, while the sensor waits.
    public private(set) var surface: BiometricSurface?
    private var asking: Task<Void, Never>?
    private var isInFront = false

    /// Which of the two to show. The menu bar panel has no password field, so it always starts with the finger.
    public func prepare() async {
        await throttle.refresh()
        await refreshBiometrics()
        asksForTouchID = biometricOption != nil && reason != .keysChanged && (isMenuBar || !app.unlocksWithPassword)
        isPrepared = true
    }

    /// Our window became the key window. A finger meant for another app must not unlock UrKey, so never otherwise.
    public func cameToFront() async {
        isInFront = true
        await prepare()
        listen()
    }

    /// The window is no longer in front, or another of our windows asks now.
    public func stopListening() {
        isInFront = false
        stopSensor()
    }

    /// The fingerprint button beside the password field, or "Unlock with Touch ID" in the menu bar panel.
    public func askForTouchID() {
        guard biometricOption != nil else { return }
        app.unlocksWithPassword = false
        asksForTouchID = true
        needsRetry = false
        isInFront = true
        listen()
    }

    /// "Use master password".
    public func usePassword() {
        app.unlocksWithPassword = true
        asksForTouchID = false
        stopSensor()
    }

    /// The lock screen is gone.
    public func disappeared() {
        stopListening()
        throttle.stop()
        isPrepared = false
        needsRetry = false
    }

    private func stopSensor() {
        surface?.cancel()
        surface = nil
    }

    private func listen() {
        guard isInFront, asksForTouchID, surface == nil, app.sshUnlock.current == nil, case .locked = app.phase else { return }
        app.startsListening(self)
        needsRetry = false
        let surface = BiometricSurface(small: !isMenuBar)
        self.surface = surface
        asking = Task { [before = asking] in
            await before?.value
            guard !surface.isCancelled else { return }
            await unlockWithBiometrics(on: surface)
            // Stopped by us: the next `cameToFront` asks again.
            guard self.surface === surface else { return }
            self.surface = nil
            needsRetry = biometricOption != nil
            if !needsRetry { asksForTouchID = false }   // locked out or no longer allowed: the password
        }
    }

    /// Stores the new Secret Key typed from the new Emergency Kit.
    public func submitNewSecretKey() async {
        guard !isBusy, let session = app.session else { return }
        let key = SecretBytes(utf8: secretKeyText)
        secretKeyText = ""
        error = nil
        do {
            try await session.enterNewSecretKey(key)
            await app.secretKeyEntered()
        } catch let failure as UrkeyError {
            error = failure
        } catch {
            self.error = .invalid("unexpected")
        }
    }

    /// "Forgot your password?", after the user confirmed: removes the local account (unsynced
    /// changes are lost) and returns to the welcome screen, where recovery starts.
    ///
    /// Never for a device-only vault, whose only copy is here: that one opens `recovery` instead.
    public func forgotPassword() async {
        guard !isDeviceOnly else { return beginDeviceRecovery() }
        do { try await app.removeLocalAccount() } catch let failure as UrkeyError { error = failure } catch { self.error = .invalid("unexpected") }
    }
}
