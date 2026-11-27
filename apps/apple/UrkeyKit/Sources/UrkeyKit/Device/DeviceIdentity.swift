import CryptoKit
import Foundation
import Security

/// This device's identity: a random id and an Ed25519 key pair. Only the public half is ever
/// sent; the 32-byte seed lives in the secret store and is read per signature (design §2).
public struct DeviceIdentity: Sendable, Equatable {
    /// Base64url, 16 random bytes.
    public let deviceId: String
    /// The Ed25519 public key (32 bytes).
    public let publicKey: Data

    /// Creates a new identity and stores its seed before returning, so a flow that fails
    /// afterwards can remove it with `delete(from:)`. Randomness is the OS CSPRNG and fails closed.
    public static func create(in store: any SecretStore) throws -> DeviceIdentity {
        var idBytes = try SystemRandom.bytes(16)
        var seed = try SystemRandom.bytes(32)
        defer {
            idBytes.resetBytes(in: 0..<idBytes.count)
            seed.resetBytes(in: 0..<seed.count)
        }
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
        let identity = DeviceIdentity(deviceId: B64URL.encode(idBytes), publicKey: key.publicKey.rawRepresentation)
        try store.write(.deviceSeed(deviceId: identity.deviceId), SecretBytes(seed))
        return identity
    }

    /// The identity for an existing seed (a returning device), or `nil` if there is none.
    public static func load(deviceId: String, from store: any SecretStore) throws -> DeviceIdentity? {
        guard let seed = try store.read(.deviceSeed(deviceId: deviceId)) else { return nil }
        let key = try seed.withData { try Curve25519.Signing.PrivateKey(rawRepresentation: $0) }
        return DeviceIdentity(deviceId: deviceId, publicKey: key.publicKey.rawRepresentation)
    }

    /// Removes the seed (sign-out, revocation, a failed enrolment).
    public func delete(from store: any SecretStore) throws {
        try store.delete(.deviceSeed(deviceId: deviceId))
    }

    /// The device description the core and the server expect (`DeviceInfo`).
    public func infoJSON(name: String, platform: String, clientVersion: String) throws -> String {
        struct Info: Encodable {
            var deviceId: String
            var devicePk: String
            var name: String
            var platform: String
            var clientVersion: String
            enum CodingKeys: String, CodingKey {
                case deviceId = "device_id", devicePk = "device_pk", name, platform
                case clientVersion = "client_version"
            }
        }
        let info = Info(
            deviceId: deviceId, devicePk: B64URL.encode(publicKey), name: name, platform: platform,
            clientVersion: clientVersion)
        return String(decoding: try JSONEncoder().encode(info), as: UTF8.self)
    }
}

enum SystemRandom {
    /// `count` bytes from the OS CSPRNG; fails closed on any error.
    static func bytes(_ count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw UrkeyError.invalid("random") }
        return data
    }
}
