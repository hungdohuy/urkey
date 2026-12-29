import Foundation
import Testing
import UrkeyCore
@testable import UrkeyKit

// Real Rust core with the fast test KDF; everything else is a fake. Test data only.

private let deviceId = "AAAAAAAAAAAAAAAAAAAAAA"
private let deviceJSON = #"{"device_id":"AAAAAAAAAAAAAAAAAAAAAA","device_pk":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","name":"test","platform":"macos-app","client_version":"0.0.0"}"#
private let loginJSON = #"{"schema":1,"type":"login","title":"Example","fields":{"username":"alice","password":"test-only-pw","urls":[{"url":"https://example.com","label":"website"}],"totp":{"secret":"GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ","algorithm":"SHA1","digits":8,"period":30}}}"#

private func makeActor() throws -> (CoreActor, InMemoryVaultStore) {
    let core = Core(deviceId: deviceId)
    _ = try core.createAccount(
        email: "test@example.test", password: Data("test-only password".utf8),
        deviceJson: deviceJSON, fastKdf: true)
    let store = InMemoryVaultStore()
    return (CoreActor(core: core, store: store), store)
}

private func editable(_ json: String) throws -> EditableItem {
    try JSONDecoder().decode(EditableItem.self, from: Data(json.utf8))
}

@Test func vaultsWorkWithTheRealCoreAndAreSaved() async throws {
    let (actor, store) = try makeActor()
    let now = Date(timeIntervalSince1970: 0)
    let item = try await actor.save(id: nil, item: try editable(loginJSON), now: now)
    let work = try await actor.saveVault(id: nil, name: "Work", now: now)
    try await actor.move(item, toVault: work, now: now)
    #expect(try await actor.listVaults() == [ItemVault(id: work, name: "Work")])
    #expect(try await actor.listItems().map(\.vaultId) == [work])
    #expect(try await actor.itemForEdit(item).document["vault_id"]?.stringValue == work)
    #expect(try store.readSync() != nil)
    await #expect(throws: UrkeyError.invalid("invalid: a vault with this name already exists")) {
        _ = try await actor.saveVault(id: nil, name: "work", now: now)
    }
    try await actor.deleteVault(work)
    #expect(try await actor.listItems().map(\.vaultId) == [nil])
}

@Test func modelsDecodeWhatTheRealCoreProduces() async throws {
    let (actor, _) = try makeActor()
    let id = try await actor.save(id: nil, item: try editable(loginJSON), now: Date(timeIntervalSince1970: 0))

    let list = try await actor.listItems()
    #expect(list.count == 1)
    #expect(list[0].id == id && list[0].title == "Example" && list[0].type == "login")
    #expect(list[0].hasTotp && list[0].pending && !list[0].conflict && list[0].editable)
    #expect(list[0].host == "example.com" && list[0].subtitle == "alice")

    // Concealed values are withheld; the flags say they exist (R-NAT-2).
    let detail = try await actor.item(id)
    #expect(detail.fields?["password"] == .null)
    #expect(detail.fields?["has_password"] == .bool(true))
    #expect(detail.fields?["totp"]?["secret"] == .null)
    #expect(detail.fields?["username"]?.stringValue == "alice")

    let edit = try await actor.itemForEdit(id)
    #expect(edit.document["fields"]?["password"]?.stringValue == "test-only-pw")

    #expect(try await actor.reveal(id, .password) == "test-only-pw")
    #expect(try await actor.reveal(id, .totpSecret) == "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ")
    // RFC 6238 appendix B, SHA-1, 8 digits, T = 59 s.
    let code = try await actor.totp(id, at: Date(timeIntervalSince1970: 59))
    #expect(code.code == "94287082" && code.period == 30)

    #expect(try await actor.search("exam") == [id])
    #expect(try await actor.search("nothing-like-this").isEmpty)

    let status = try await actor.status()
    #expect(status == SyncCounts(pending: 1, conflicts: 0, quarantined: 0, failed: 0, rollback: false, unreadEvents: 0))
    #expect(try await actor.conflicts().isEmpty)
    #expect(try await actor.events().isEmpty)
    #expect(try await actor.cursor() == 0)
}

@Test func theOutboxIsPreparedAsOnePushRequest() async throws {
    let (actor, _) = try makeActor()
    #expect(try await actor.preparePush() == nil)
    _ = try await actor.save(id: nil, item: try editable(loginJSON), now: Date())
    let request = try #require(try await actor.preparePush())
    let object = try #require(try JSONSerialization.jsonObject(with: request) as? [String: Any])
    #expect((object["mutations"] as? [Any])?.count == 1)
}

@Test func mutationsSaveTheSyncStateBeforeReturning() async throws {
    let (actor, store) = try makeActor()
    #expect(store.writes == 0)
    let id = try await actor.save(id: nil, item: try editable(loginJSON), now: Date())
    #expect(store.writes == 1)
    let saved = try #require(try store.readSync())
    // The saved state is ciphertext and public data only (crypto §8, data-model §4.1).
    for secret in ["test-only-pw", "alice", "Example", "GEZDGNBVGY3TQOJQ"] {
        #expect(!saved.contains(secret))
    }
    try await actor.delete(id)
    #expect(store.writes == 2)
}

@Test func suspendedPersistenceWritesNothingUntilLock() async throws {
    let (actor, store) = try makeActor()
    await actor.suspendPersistence()
    _ = try await actor.save(id: nil, item: try editable(loginJSON), now: Date())
    #expect(store.writes == 0)
    await actor.lock()
    #expect(store.writes == 0)
}

@Test func lockSavesWipesAndBumpsTheEpoch() async throws {
    let (actor, store) = try makeActor()
    let id = try await actor.save(id: nil, item: try editable(loginJSON), now: Date())
    let before = await actor.lockEpoch
    let writes = store.writes
    await actor.lock()
    #expect(await actor.lockEpoch == before + 1)
    #expect(await actor.isUnlocked == false)
    #expect(store.writes == writes + 1)
    await #expect(throws: UrkeyError.locked) { _ = try await actor.listItems() }
    await #expect(throws: UrkeyError.locked) { _ = try await actor.reveal(id, .password) }
}

@Test func coreErrorsMapToCodesWithoutValues() {
    #expect(UrkeyError(CoreError.Failed(code: "locked")) == .locked)
    #expect(UrkeyError(CoreError.Failed(code: "decrypt")) == .couldNotUnlock)
    #expect(UrkeyError(CoreError.Failed(code: "password_required")) == .passwordRequired)
    #expect(UrkeyError(CoreError.Failed(code: "read_only")) == .invalid("read_only"))
    #expect(UrkeyError(CoreError.Failed(code: "invalid: no account")) == .invalid("invalid: no account"))
}

@Test func unlockWithoutAnAccountFailsWithACodeOnly() async throws {
    let actor = CoreActor(deviceId: deviceId, store: InMemoryVaultStore())
    let password = SecretBytes(utf8: "test-only password")
    let key = SecretBytes(Data(repeating: 1, count: 16))
    await #expect(throws: UrkeyError.invalid("invalid: no account")) {
        try await actor.unlock(password: password, secretKey: key)
    }
}

@Test func savedSyncStateLoadsBackIntoANewActor() async throws {
    let (actor, store) = try makeActor()
    _ = try await actor.save(id: nil, item: try editable(loginJSON), now: Date())
    let saved = try #require(try store.readSync())
    let fresh = CoreActor(deviceId: deviceId, store: InMemoryVaultStore(sync: saved))
    try await fresh.load(account: nil)
    #expect(try await fresh.status().pending == 1)
}
