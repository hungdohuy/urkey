#if os(macOS)
import Foundation
import Testing
import UrkeyCore
@testable import UrkeyKit

// A locked vault and Apple's own `ssh-keygen` as the client (ADR 0030): it asks the agent for its keys, the
// vault is unlocked meanwhile, and the same run gets its signature. Real core and socket; the key is made
// for the test and thrown away.

private struct NeverAsked: SSHPrompter {
    func ask(_ request: SSHRequest) async -> SSHReply {
        Issue.record("asked a second time")
        return .deny
    }
}

/// "Unlocks" with the test password, or refuses.
private final class TestUnlocker: SSHUnlocker, @unchecked Sendable {   // set up before it is used
    var open: (@Sendable () async throws -> Void)?
    func unlock(for request: SSHUnlockRequest) async -> SSHUnlockProof {
        guard let open else { return .none }
        do { try await open() } catch {
            Issue.record("unlock failed")
            return .none
        }
        return .password
    }
}

private func run(_ arguments: [String], socket: String = "") async throws -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
    process.arguments = arguments
    process.environment = ["SSH_AUTH_SOCK": socket, "PATH": "/usr/bin:/bin"]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    return try await withCheckedThrowingContinuation { continuation in
        process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
        do { try process.run() } catch { continuation.resume(throwing: error) }
    }
}

@Test func aRealClientGetsItsSignatureAfterTheUnlockWithoutTryingAgain() async throws {
    let directory = URL(fileURLWithPath: "/tmp/urkey-unlock-\(getpid())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let key = directory.appendingPathComponent("key"), file = directory.appendingPathComponent("file")
    let signature = file.appendingPathExtension("sig")
    #expect(try await run(["-q", "-t", "ed25519", "-N", "", "-C", "test only", "-f", key.path]) == 0)
    try Data("signed".utf8).write(to: file)

    let password = "test-only password"
    let environment = UrkeyEnvironment(
        secrets: Device(server: FakeAccountServer()).secrets, vault: InMemoryVaultStore(),
        transport: Device(server: FakeAccountServer()).transport, now: { Date() },
        apiOrigin: "http://localhost:8787", clientVersion: "0.1.0", fastKDF: true)
    let session = try await AccountService(environment: environment)
        .createAccount(email: "ssh@example.test", password: SecretBytes(utf8: password), deviceName: "Test Mac").session
    let fields = try CoreTools().importSSH(pem: SecretBytes(try Data(contentsOf: key)), passphrase: SecretBytes(utf8: ""))
    _ = try await session.core.save(
        id: nil, item: EditableItem(document: .object([
            "schema": .number(1), "type": .string("ssh_key"), "title": .string("test only"), "fields": fields,
        ])), now: Date())
    // Only the public half stays on disk: the signature can come from the agent alone.
    try FileManager.default.removeItem(at: key)

    let unlocker = TestUnlocker()
    let host = SSHAgentHost(
        core: session.core, policy: SSHConfirmPolicy(settings: InMemorySSHSettingsStore(), prompter: NeverAsked(), clock: ContinuousClock()),
        unlocker: unlocker, socket: directory.appendingPathComponent("a/agent.sock"))
    try await host.start()
    await session.lock()
    await host.suspend()
    let sign = ["-Y", "sign", "-n", "file", "-f", key.path + ".pub", file.path]

    #expect(try await run(sign, socket: host.socket.path) != 0, "refused: no signature")
    #expect(!FileManager.default.fileExists(atPath: signature.path))

    unlocker.open = {
        try await session.unlock(password: SecretBytes(utf8: password))
        try await host.start()
    }
    #expect(try await run(sign, socket: host.socket.path) == 0)
    #expect(FileManager.default.fileExists(atPath: signature.path))
    await host.stop()
}
#endif
