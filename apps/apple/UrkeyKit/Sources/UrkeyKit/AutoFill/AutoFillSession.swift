import Foundation

/// The AutoFill extension's view of the vault for one request (ios-app.md §6, ADR 0022).
///
/// - Reads the profile and the sync state from the shared container through a `ReadOnlyVaultStore`
///   (wrapped here, so a caller cannot forget it) and the Secret Key from the shared Keychain group.
/// - Never reads the device seed, never uses the network, never writes a file or a Keychain item.
/// - Builds a fresh `Core` at each unlock; `lock()` wipes it and drops it. A new request makes a new
///   session, so nothing stays unlocked between requests (R-IOS-3).
public actor AutoFillSession: AutoFillProviding {
    /// The least memory ever required: the default 64 MiB of Argon2id plus the core and the UI
    /// (ios-app.md §6.3).
    public static let minimumMemory: UInt64 = 96 * 1024 * 1024
    /// Headroom on top of the account's own Argon2id memory cost (`m_kib`, crypto §4.2).
    public static let memoryHeadroom: UInt64 = 32 * 1024 * 1024

    /// What the unlock needs: the account's own `m_kib` plus the headroom, never below
    /// `minimumMemory`. A cached account whose parameters cannot be read needs the minimum only
    /// (the core then refuses it on its own).
    static func requiredMemory(for profile: Profile) -> UInt64 {
        guard let text = profile.account?["kdf_params"]?.stringValue, let bytes = B64URL.decode(text),
            bytes.count == 13
        else { return minimumMemory }
        let kib = bytes.dropFirst().prefix(4).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return max(minimumMemory, kib * 1024 + memoryHeadroom)
    }

    private let store: ReadOnlyVaultStore
    private let secrets: any SecretStore
    private let memory: any MemoryProbe
    private let now: @Sendable () -> Date
    private var core: CoreActor?
    /// Bumped by every `lock()`. An unlock that was suspended while one ran must not store its core.
    private var lockGeneration = 0
    /// Test seam: runs after the key derivation finished, before the core is stored.
    var afterDerivation: (@Sendable () async -> Void)?

    func setAfterDerivation(_ hook: (@Sendable () async -> Void)?) { afterDerivation = hook }

    public init(
        vault: any VaultStore, secrets: any SecretStore, memory: any MemoryProbe = LiveMemoryProbe(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = ReadOnlyVaultStore(vault)
        self.secrets = secrets
        self.memory = memory
        self.now = now
    }

    // MARK: checks (ios-app.md §6.6)

    public func check() -> AutoFillRefusal? {
        refusal(for: try? store.readProfile())
    }

    private func refusal(for profile: Profile?) -> AutoFillRefusal? {
        guard let profile else { return .notSetUp }
        if profile.revoked { return .revoked }
        let key = (try? secrets.read(.accountSecretKey(accountId: profile.accountId))) ?? nil
        if profile.needsSecretKey || key == nil { return .needsSecretKey }
        if profile.pendingAccount != nil { return .vaultKeyChanged }
        if profile.account == nil { return .needsFirstSync }
        if memory.availableBytes() < Self.requiredMemory(for: profile) { return .lowMemory }
        return nil
    }

    // MARK: unlock and lock

    public func unlock(password: SecretBytes) async throws {
        let profile = try? store.readProfile()
        if let refused = refusal(for: profile) { throw refused }
        guard let profile, let accountJSON = try? profile.accountJSON(),
            let secretKey = (try? secrets.read(.accountSecretKey(accountId: profile.accountId))) ?? nil
        else { throw AutoFillRefusal.notSetUp }
        await lock()
        let generation = lockGeneration
        let fresh = CoreActor(deviceId: profile.deviceId, store: store)
        do {
            try await fresh.load(account: accountJSON)
            try await fresh.unlock(password: password, secretKey: secretKey)
        } catch {
            await fresh.lock()
            // One error whichever input was wrong, or whatever else failed (crypto §10).
            throw UrkeyError.couldNotUnlock
        }
        await afterDerivation?()
        // `lock()` can run while the key derivation is suspended here (the sheet was closed):
        // then this core must not outlive it.
        guard generation == lockGeneration else {
            await fresh.lock()
            throw UrkeyError.locked
        }
        core = fresh
    }

    public func lock() async {
        lockGeneration += 1
        let current = core
        core = nil
        await current?.lock()
    }

    // MARK: choosing

    public func matches(for services: [AutoFillService], oneTimeCodeOnly: Bool) async throws -> [AutoFillChoice] {
        let core = try unlocked()
        let found = try await core.autofillCandidates(Self.servicesJSON(services))
        let withTotp = Set(try await core.listItems().filter(\.hasTotp).map(\.id))
        return found.compactMap { candidate in
            let totp = withTotp.contains(candidate.id)
            guard !oneTimeCodeOnly || totp else { return nil }
            return AutoFillChoice(
                id: candidate.id, title: candidate.title, username: candidate.username, host: candidate.host,
                matches: true, hasTotp: totp)
        }
    }

    public func allLogins(query: String, oneTimeCodeOnly: Bool) async throws -> [AutoFillChoice] {
        let core = try unlocked()
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let wanted: Set<String>? = trimmed.isEmpty ? nil : Set(try await core.search(trimmed))
        return try await core.listItems()
            .filter { $0.type == "login" && (wanted?.contains($0.id) ?? true) && (!oneTimeCodeOnly || $0.hasTotp) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            .map {
                AutoFillChoice(
                    id: $0.id, title: $0.title, username: $0.subtitle, host: $0.host, matches: false,
                    hasTotp: $0.hasTotp)
            }
    }

    // MARK: filling

    public func credential(_ id: String) async throws -> AutoFillCredential {
        let core = try unlocked()
        return AutoFillCredential(
            username: try await core.reveal(id, .username), password: try await core.reveal(id, .password))
    }

    public func oneTimeCode(_ id: String) async throws -> String {
        try await unlocked().totp(id, at: now()).code
    }

    // MARK: helpers

    private func unlocked() throws -> CoreActor {
        guard let core else { throw UrkeyError.locked }
        return core
    }

    /// The `services_json` the core expects: `[{"kind":"domain"|"url","value":…}]`.
    static func servicesJSON(_ services: [AutoFillService]) throws -> String {
        let list = services.map { ["kind": $0.kind.rawValue, "value": $0.value] }
        guard let data = try? JSONSerialization.data(withJSONObject: list) else { throw UrkeyError.invalid("services") }
        return String(decoding: data, as: UTF8.self)
    }
}
