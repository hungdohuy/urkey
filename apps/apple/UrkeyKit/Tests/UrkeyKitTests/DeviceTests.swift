import CryptoKit
import Foundation
import Testing
@testable import UrkeyKit

// Test data only. The RFC 8032 §7.1 test 1 key is public and must never be used for real data.

private func hexData(_ hex: String) -> Data {
    var data = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        data.append(UInt8(hex[index..<next], radix: 16)!)
        index = next
    }
    return data
}

private let rfcSeed = hexData("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60")
private let rfcPublic = hexData("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a")

private func message(_ label: String, _ payload: String = "payload") -> Data {
    Data(lengthPrefixed: Data(label.utf8)) + Data(payload.utf8)
}

private func storeWithRFCSeed(deviceId: String = "dev") throws -> InMemorySecretStore {
    let store = InMemorySecretStore()
    try store.write(.deviceSeed(deviceId: deviceId), SecretBytes(rfcSeed))
    return store
}

@Test func rfc8032SeedGivesTheExpectedPublicKey() throws {
    let key = try Curve25519.Signing.PrivateKey(rawRepresentation: rfcSeed)
    #expect(key.publicKey.rawRepresentation == rfcPublic)
    let identity = try DeviceIdentity.load(deviceId: "dev", from: try storeWithRFCSeed())
    #expect(identity?.publicKey == rfcPublic)
}

@Test(arguments: ["create", "login", "refresh", "recovery"])
func signerSignsTheFourDeviceLabelsAndTheSignatureVerifies(label: String) throws {
    let signer = DeviceSigner(store: try storeWithRFCSeed(), deviceId: "dev")
    let msg = message("urkey/v1/sig/\(label)")
    let signature = try signer.sign(msg)
    let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: rfcPublic)
    #expect(publicKey.isValidSignature(signature, for: msg))
    // A signature for one message is not valid for another.
    #expect(!publicKey.isValidSignature(signature, for: msg + Data([0])))
}

@Test func signerRefusesStepUpAndEverythingElse() throws {
    let signer = DeviceSigner(store: try storeWithRFCSeed(), deviceId: "dev")
    let refused = [
        message("urkey/v1/sig/stepup"),
        message("urkey/v1/sig/login-extra"),   // the length prefix makes the match exact
        message("urkey/v1/sig/logi"),
        message("urkey/v2/sig/login"),
        Data("urkey/v1/sig/login".utf8),       // no length prefix
        Data(),
        Data([0, 0, 0]),
    ]
    for m in refused {
        #expect(throws: UrkeyError.invalid("invalid: unexpected message")) { try signer.sign(m) }
    }
}

@Test func signerWithoutASeedReportsARemovedDevice() throws {
    let signer = DeviceSigner(store: InMemorySecretStore(), deviceId: "gone")
    #expect(throws: UrkeyError.revoked) { try signer.sign(message("urkey/v1/sig/refresh")) }
}

@Test func newIdentitiesAreRandomAndStoreTheirSeed() throws {
    let store = InMemorySecretStore()
    let a = try DeviceIdentity.create(in: store)
    let b = try DeviceIdentity.create(in: store)
    #expect(a.deviceId != b.deviceId && a.publicKey != b.publicKey)
    #expect(B64URL.decode(a.deviceId)?.count == 16)
    #expect(a.publicKey.count == 32)
    #expect(store.names == [.deviceSeed(deviceId: a.deviceId), .deviceSeed(deviceId: b.deviceId)])

    // The stored seed is the one behind the public key, and signing works end to end.
    #expect(try DeviceIdentity.load(deviceId: a.deviceId, from: store) == a)
    let signature = try DeviceSigner(store: store, deviceId: a.deviceId).sign(message("urkey/v1/sig/create"))
    let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: a.publicKey)
    #expect(publicKey.isValidSignature(signature, for: message("urkey/v1/sig/create")))

    try a.delete(from: store)
    #expect(store.names == [.deviceSeed(deviceId: b.deviceId)])
    #expect(try DeviceIdentity.load(deviceId: a.deviceId, from: store) == nil)
}

@Test func deviceInfoJSONMatchesWhatTheCoreAndServerExpect() throws {
    let identity = try DeviceIdentity.create(in: InMemorySecretStore())
    let json = try identity.infoJSON(name: "My Mac", platform: "macos-app", clientVersion: "0.1.0")
    let object = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: String])
    #expect(object["device_id"] == identity.deviceId)
    #expect(B64URL.decode(try #require(object["device_pk"])) == identity.publicKey)
    #expect(object["name"] == "My Mac" && object["client_version"] == "0.1.0")
    // The server accepts platforms matching [a-z0-9-]{1,32} (cloud/workers/api/src/validate.ts).
    #expect(object["platform"]?.range(of: "^[a-z0-9-]{1,32}$", options: .regularExpression) != nil)
}

@Test func secretNamesAreScopedByAccountAndDevice() {
    #expect(SecretName.accountSecretKey(accountId: "A1").account == "ask:A1")
    #expect(SecretName.deviceSeed(deviceId: "D1").account == "device-seed:D1")
    #expect(SecretName.accountSecretKey(accountId: "A1") != .accountSecretKey(accountId: "A2"))
}

@Test func inMemorySecretStoreReplacesAndDeletes() throws {
    let store = InMemorySecretStore()
    let name = SecretName.accountSecretKey(accountId: "A1")
    #expect(try store.read(name) == nil)
    try store.write(name, SecretBytes(Data([1, 2, 3])))
    try store.write(name, SecretBytes(Data([4, 5])))
    #expect(try store.read(name)?.withData { $0 } == Data([4, 5]))
    try store.delete(name)
    try store.delete(name)   // deleting a missing value is fine
    #expect(try store.read(name) == nil)
}
