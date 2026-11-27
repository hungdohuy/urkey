import CryptoKit
import Foundation

/// Signs with the device key, and only the five messages the core hands to the platform
/// (design §2.1): create, login (also re-register), refresh and recovery login.
///
/// Defence in depth: any message that does not start with the length-prefixed label of one of
/// those flows is refused, in particular the step-up label (signed by `auth_sk` inside the core).
/// A bug elsewhere cannot turn the device key into a general signing oracle.
///
/// The seed is read from the secret store for every signature and not cached, so nothing holds
/// the key while the app is locked. CryptoKit signatures are randomized but standard Ed25519
/// ones: tests compare public keys with RFC 8032 and verify signatures, never compare them.
public struct DeviceSigner: Sendable {
    static let allowedLabels = ["create", "login", "refresh", "recovery"].map { "urkey/v1/sig/\($0)" }

    let store: any SecretStore
    let deviceId: String

    public init(store: any SecretStore, deviceId: String) {
        self.store = store
        self.deviceId = deviceId
    }

    public func sign(_ message: Data) throws -> Data {
        try Self.check(message)
        // No seed means this device was removed or signed out: the same state as a revoked one.
        guard let seed = try store.read(.deviceSeed(deviceId: deviceId)) else { throw UrkeyError.revoked }
        let key = try seed.withData { try Curve25519.Signing.PrivateKey(rawRepresentation: $0) }
        return try key.signature(for: message)
    }

    /// `LP(label)` is `u32be(len) ‖ label`; the length prefix makes the match exact.
    static func check(_ message: Data) throws {
        for label in allowedLabels {
            let prefix = Data(lengthPrefixed: Data(label.utf8))
            if message.starts(with: prefix) { return }
        }
        throw UrkeyError.invalid("invalid: unexpected message")
    }
}

extension Data {
    /// `u32be(len(x)) ‖ x`, the length-prefixed encoding of the crypto spec (§1).
    init(lengthPrefixed bytes: Data) {
        var length = UInt32(bytes.count).bigEndian
        self = Data(bytes: &length, count: 4) + bytes
    }
}
