import Foundation

/// Per-key choices for the app's SSH agent (ADR 0023). Kept per device, not synced (design
/// `ssh-confirm.md` §6): a key you have not configured on this Mac gets the safe defaults.
public struct SSHKeySettings: Sendable, Equatable, Codable {
    /// Ask before every use of this key. On by default.
    public var confirmEachUse: Bool
    /// Also require Touch ID after the user allows. Only used while `confirmEachUse` is on.
    public var requireTouchID: Bool

    public static let `default` = SSHKeySettings(confirmEachUse: true, requireTouchID: false)

    public init(confirmEachUse: Bool = true, requireTouchID: Bool = false) {
        self.confirmEachUse = confirmEachUse
        self.requireTouchID = requireTouchID
    }

    enum CodingKeys: String, CodingKey {
        case confirmEachUse = "confirm_each_use"
        case requireTouchID = "require_touch_id"
    }
}

/// Where the per-key settings (by key fingerprint) and the pre-approved applications live.
public protocol SSHSettingsStore: Sendable {
    /// The settings for `fingerprint`, or the defaults. Never throws: a damaged store means defaults.
    func settings(for fingerprint: String) -> SSHKeySettings
    func set(_ settings: SSHKeySettings, for fingerprint: String) throws
    /// The pre-approved applications (ADR 0028); empty when nothing was approved or the store is damaged.
    func approvedApplications() -> [SSHApprovedApplication]
    /// Changes the list in one step (the prompt and Settings can both write).
    func updateApprovedApplications(_ change: (inout [SSHApprovedApplication]) -> Void) throws
    /// Forgets everything (sign-out): the next account starts with the safe defaults.
    func removeAll() throws
}

/// Keeps the settings in memory (tests).
public final class InMemorySSHSettingsStore: SSHSettingsStore, @unchecked Sendable {
    private let lock = NSLock()
    private var all: [String: SSHKeySettings] = [:]
    private var applications: [SSHApprovedApplication] = []
    public init() {}
    public func settings(for fingerprint: String) -> SSHKeySettings {
        lock.withLock { all[fingerprint] ?? .default }
    }
    public func set(_ settings: SSHKeySettings, for fingerprint: String) throws {
        lock.withLock { all[fingerprint] = settings }
    }
    public func approvedApplications() -> [SSHApprovedApplication] { lock.withLock { applications } }
    public func updateApprovedApplications(_ change: (inout [SSHApprovedApplication]) -> Void) throws {
        lock.withLock { change(&applications) }
    }
    public func removeAll() throws {
        lock.withLock {
            all = [:]
            applications = []
        }
    }
}

/// `ssh-agent.json` next to the profile (mode 0600, replaced atomically). Versioned; a file this
/// build cannot read, or an unknown version, is ignored and everything falls back to the safe
/// defaults (confirm each use, no approved application), never to "allow". Version 1 had no applications.
public final class FileSSHSettingsStore: SSHSettingsStore, @unchecked Sendable {
    static let currentVersion = 2
    private struct File: Codable {
        var version = FileSSHSettingsStore.currentVersion
        var keys: [String: SSHKeySettings] = [:]
        var applications: [SSHApprovedApplication]?
    }

    private let url: URL
    private let lock = NSLock()
    private var cache: File?

    public init(directory: URL) {
        url = directory.appendingPathComponent("ssh-agent.json")
    }

    private func load() -> File {
        if let cache { return cache }
        var file = File()
        if let data = try? Data(contentsOf: url), let read = try? JSONDecoder().decode(File.self, from: data) {
            switch read.version {
            case Self.currentVersion: file = read
            case 1: file.keys = read.keys
            default: break
            }
        }
        cache = file
        return file
    }

    private func save(_ file: File) throws {
        let data = try JSONEncoder().encode(file)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        cache = file
    }

    public func settings(for fingerprint: String) -> SSHKeySettings {
        lock.withLock { load().keys[fingerprint] ?? .default }
    }

    public func set(_ settings: SSHKeySettings, for fingerprint: String) throws {
        try lock.withLock {
            var file = load()
            file.keys[fingerprint] = settings
            try save(file)
        }
    }

    public func approvedApplications() -> [SSHApprovedApplication] {
        lock.withLock { load().applications ?? [] }
    }

    public func updateApprovedApplications(_ change: (inout [SSHApprovedApplication]) -> Void) throws {
        try lock.withLock {
            var file = load()
            var list = file.applications ?? []
            change(&list)
            file.applications = list
            try save(file)
        }
    }

    public func removeAll() throws {
        try lock.withLock {
            cache = File()
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }
}
