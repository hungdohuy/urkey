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

/// Where the per-key settings live, keyed by key fingerprint.
public protocol SSHSettingsStore: Sendable {
    /// The settings for `fingerprint`, or the defaults. Never throws: a damaged store means defaults.
    func settings(for fingerprint: String) -> SSHKeySettings
    func set(_ settings: SSHKeySettings, for fingerprint: String) throws
}

/// Keeps the settings in memory (tests).
public final class InMemorySSHSettingsStore: SSHSettingsStore, @unchecked Sendable {
    private let lock = NSLock()
    private var all: [String: SSHKeySettings] = [:]
    public init() {}
    public func settings(for fingerprint: String) -> SSHKeySettings {
        lock.withLock { all[fingerprint] ?? .default }
    }
    public func set(_ settings: SSHKeySettings, for fingerprint: String) throws {
        lock.withLock { all[fingerprint] = settings }
    }
}

/// `ssh-agent.json` next to the profile (mode 0600, replaced atomically). Versioned; a file this
/// build cannot read, or an unknown version, is ignored and everything falls back to the safe
/// defaults (confirm each use), never to "allow".
public final class FileSSHSettingsStore: SSHSettingsStore, @unchecked Sendable {
    static let currentVersion = 1
    private struct File: Codable {
        var version: Int
        var keys: [String: SSHKeySettings]
    }

    private let url: URL
    private let lock = NSLock()
    private var cache: [String: SSHKeySettings]?

    public init(directory: URL) {
        url = directory.appendingPathComponent("ssh-agent.json")
    }

    private func load() -> [String: SSHKeySettings] {
        if let cache { return cache }
        var keys: [String: SSHKeySettings] = [:]
        if let data = try? Data(contentsOf: url),
            let file = try? JSONDecoder().decode(File.self, from: data), file.version == Self.currentVersion
        {
            keys = file.keys
        }
        cache = keys
        return keys
    }

    public func settings(for fingerprint: String) -> SSHKeySettings {
        lock.withLock { load()[fingerprint] ?? .default }
    }

    public func set(_ settings: SSHKeySettings, for fingerprint: String) throws {
        try lock.withLock {
            var keys = load()
            keys[fingerprint] = settings
            let data = try JSONEncoder().encode(File(version: Self.currentVersion, keys: keys))
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            cache = keys
        }
    }
}
