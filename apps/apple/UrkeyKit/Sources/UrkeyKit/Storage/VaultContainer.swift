import Foundation

/// Where the app keeps its files (design §3).
public enum VaultContainer {
    /// `<container>/urkey`: inside the App Group container when `appGroup` is given (so the iOS
    /// AutoFill extension can read it), otherwise in Application Support, which is inside the
    /// sandbox container for a sandboxed app. Nothing is created here; `FileVaultStore` creates
    /// the directory (mode 0700) on its first write.
    ///
    /// Pass `appGroup` only when the build has the App Group entitlement (a team id, design §8.2
    /// question 1). An unsandboxed macOS process is given a path for any group name, and iOS
    /// returns none without the entitlement, so this function cannot tell the cases apart.
    public static func defaultDirectory(
        appGroup: String? = nil, fileManager: FileManager = .default
    ) throws -> URL {
        if let appGroup, let group = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
            return group.appendingPathComponent("urkey", isDirectory: true)
        }
        let support = try fileManager.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        return support.appendingPathComponent("urkey", isDirectory: true)
    }

    /// The app's SSH agent socket (ADR 0023): a different file from the CLI agent's `agent.sock`, so
    /// the two never fight over a path. Unix socket paths are limited to 103 bytes on macOS, and the
    /// sandbox container's Application Support path is already about 97 bytes for a 3-letter user
    /// name, so the socket sits directly in the container's `Library` (about 67 bytes) or the App
    /// Group container.
    public static func agentSocket(appGroup: String? = nil, fileManager: FileManager = .default) throws -> URL {
        if let appGroup, let group = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
            return group.appendingPathComponent("urkey-agent.sock")
        }
        let library = try fileManager.url(for: .libraryDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        return library.appendingPathComponent("urkey-agent.sock")
    }
}
