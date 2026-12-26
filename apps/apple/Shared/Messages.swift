import SwiftUI
import UrkeyAppModel
import UrkeyKit
#if os(iOS)
import UIKit
#endif

/// The word for this device in user-visible text: "Mac", "iPhone" or "iPad" (one constant, so the
/// messages are not hard-coded to the Mac). Read on the main actor, where the views run.
enum DeviceWord {
    @MainActor static var name: String {
        #if os(macOS)
        "Mac"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }
}

/// The words shown for an error. One generic message per failure kind: a wrong password, a wrong
/// Secret Key and a damaged envelope all read the same (crypto §10). Never a value.
extension UrkeyError {
    @MainActor var message: String {
        switch self {
        case .couldNotUnlock: "Couldn't unlock. Check your master password."
        case .signInFailed: "Couldn't sign in. Check your email, Secret Key and master password."
        case .passwordRequired: "Enter your master password to continue."
        case .secretKeyMissing: "Enter your new Secret Key to continue."
        case .network: "No connection. Check your internet and try again."
        case .throttled(let seconds): "Too many attempts. Try again in \(ThrottleCountdown.format(seconds))."
        case .rateLimited: "Too many attempts. Wait a minute and try again."
        case .updateRequired: "This version of UrKey is too old. Update it to continue."
        case .revoked: "This \(DeviceWord.name) was removed from your account."
        case .unknownDevice: "The server doesn't recognise this \(DeviceWord.name)."
        case .server(409, "email_taken"): "That email already has an account."
        case .server(403, "registration_closed"):
            "The server didn't accept that setup code. Check it, or ask the server's administrator for a new one."
        case .notAnUrkeyServer: "That address isn't an UrKey server. A website and its server can have different addresses: ask for the server address."
        case .server: "The server refused the request. Try again in a moment."
        case .locked: "UrKey is locked."
        case .noServer: "This vault is on this \(DeviceWord.name) only, so there is no server to ask."
        case .vaultExists: "A vault is already saved on this \(DeviceWord.name), and UrKey won't replace it. Reopen UrKey to unlock it."
        case .unconfirmed: "The change could not be confirmed. Both your old and new secret work for now."
        case .invalid(let code) where code.contains("secret key"): "That Secret Key doesn't look right."
        case .invalid(let code) where code.contains("recovery key"): "That Recovery Key doesn't look right."
        case .invalid: "Something went wrong. Try again."
        }
    }
}

/// What the AutoFill sheet says when it cannot fill (ios-app.md §6.6). A credential provider cannot
/// open its app, so each text tells the user what to do there.
extension AutoFillRefusal {
    @MainActor var message: String {
        switch self {
        case .notSetUp: "Set up UrKey in the app first."
        case .revoked: "This \(DeviceWord.name) was removed from your account."
        case .needsSecretKey: "Open UrKey and enter your Secret Key."
        case .vaultKeyChanged: "Your vault key changed on another device. Open UrKey to unlock."
        case .needsFirstSync: "Open UrKey once to finish setup."
        case .lowMemory: "Open UrKey to unlock."
        }
    }
}

extension FormProblem {
    @MainActor var message: String {
        switch self {
        case .emailMissing: "Enter your email address."
        case .passwordTooShort: "Use at least 10 characters for your master password."
        case .passwordsDoNotMatch: "The two passwords don't match."
        case .secretKeyInvalid: "That Secret Key doesn't look right. Check it against your Emergency Kit."
        case .recoveryKeyMissing: "Enter your Recovery Key."
        case .deviceNameMissing: "Give this \(DeviceWord.name) a name."
        case .serverInvalid: "Enter a server address like https://urkey.example.com. Only a server on this \(DeviceWord.name) can use http."
        case .setupCodeInvalid: "Enter the setup code from your server's administrator: 26 letters and digits."
        }
    }
}

extension OnboardingModel {
    /// The message for a failed form. With an own server, "no connection" often means a wrong address.
    @MainActor var errorMessage: String? { error.map(message) }

    @MainActor private func message(_ error: UrkeyError) -> String {
        guard error == .network else { return error.message }
        return usesOwnServer
            ? "Couldn't reach your server. Check its address and your connection."
            : "Couldn't reach the server. Check your connection and try again."
    }

    /// The line under the server address, and whether it is good, bad or plain information.
    @MainActor var serverNote: (text: String, isGood: Bool?) {
        switch serverCheck {
        case .unchecked:
            #if os(macOS)
            ("The address of your server's API. For Docker on this Mac it is http://localhost:8787.", nil)
            #else
            ("The address of your server's API.", nil)
            #endif
        case .checking: ("Checking the server…", nil)
        case .found: ("UrKey server found", true)
        case .badAddress: (FormProblem.serverInvalid.message, false)
        case .failed(let error): (message(error), false)
        }
    }
}

extension LockReason {
    @MainActor var message: String {
        switch self {
        case .manual: "Locked."
        case .idle(let minutes): "Locked after \(minutes) minute\(minutes == 1 ? "" : "s") of inactivity."
        case .sleep: "Locked when your \(DeviceWord.name) went to sleep."
        case .screenLocked: "Locked when the screen locked."
        case .background(let minutes):
            minutes == 0
                ? "Locked when you left UrKey."
                : "Locked after \(minutes) minute\(minutes == 1 ? "" : "s") in the background."
        case .userSwitch: "Locked when you switched users."
        case .keysChanged: "Your vault key was changed on another device. Unlock to continue."
        }
    }
}

extension SyncUIState {
    @MainActor var message: String {
        switch self {
        case .synced: "Synced"
        case .syncing: "Syncing…"
        case .offline(let pending): pending == 0 ? "Offline" : "Offline · \(pending) change\(pending == 1 ? "" : "s") waiting"
        case .needsAttention(let count): "\(count) item\(count == 1 ? "" : "s") need attention"
        case .error: "Sync problem"
        case .updateRequired: "Update required to sync"
        case .unknownDevice: "This \(DeviceWord.name) isn't known to the server"
        case .deviceOnly: "On this \(DeviceWord.name) only"
        }
    }
}
