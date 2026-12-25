import Foundation

/// The profile and sync state as two plain files in one directory (design §3):
///
/// - `profile.json`: `Profile`, versioned.
/// - `sync.json`: line 1 is `{"format":"urkey-sync","version":1}`, line 2 is the core's JSON verbatim.
///
/// - `biometric-unlock.bin`: the biometric VMK wrap (container kind 0x08), ciphertext only.
///
/// All hold only public data and ciphertext. Writes are atomic (temp file and rename), so a
/// reader (the iOS AutoFill extension later, ADR 0022) sees the old or the new file, never half of
/// one. The directory is mode 0700 and the files 0600; on iOS they also use file protection.
public final class FileVaultStore: VaultStore, @unchecked Sendable {
    static let syncFormat = "urkey-sync"
    static let syncVersion = 1

    private let directory: URL
    private let lock = NSLock()
    private var profileURL: URL { directory.appendingPathComponent("profile.json") }
    private var syncURL: URL { directory.appendingPathComponent("sync.json") }
    private var wrapURL: URL { directory.appendingPathComponent("biometric-unlock.bin") }

    /// `directory` is created on first write. See `VaultContainer.defaultDirectory`.
    public init(directory: URL) {
        self.directory = directory
    }

    // MARK: sync state

    public func readSync() throws -> String? {
        try lock.withLock {
            guard let data = try read(syncURL) else { return nil }
            guard let newline = data.firstIndex(of: 0x0A) else { throw UrkeyError.invalid("sync file") }
            struct Header: Decodable {
                var format: String
                var version: Int
            }
            guard let header = try? JSONDecoder().decode(Header.self, from: data[..<newline]),
                header.format == Self.syncFormat
            else { throw UrkeyError.invalid("sync file") }
            guard header.version == Self.syncVersion else { throw UrkeyError.invalid("sync version") }
            return String(decoding: data[data.index(after: newline)...], as: UTF8.self)
        }
    }

    public func writeSync(_ json: String) throws {
        let header = #"{"format":"\#(Self.syncFormat)","version":\#(Self.syncVersion)}"#
        try lock.withLock { try write(Data((header + "\n" + json).utf8), to: syncURL) }
    }

    // MARK: profile

    public func readProfile() throws -> Profile? {
        try lock.withLock {
            guard let data = try read(profileURL) else { return nil }
            struct Probe: Decodable { var version: Int }
            guard let probe = try? JSONDecoder().decode(Probe.self, from: data) else {
                throw UrkeyError.invalid("profile file")
            }
            guard [Profile.currentVersion, Profile.deviceOnlyVersion].contains(probe.version) else { throw UrkeyError.invalid("profile version") }
            do {
                return try JSONDecoder().decode(Profile.self, from: data)
            } catch {
                throw UrkeyError.invalid("profile file")
            }
        }
    }

    public func writeProfile(_ profile: Profile) throws {
        let data = try JSONEncoder().encode(profile)
        try lock.withLock { try write(data, to: profileURL) }
    }

    // MARK: biometric wrap

    public func readBiometricWrap() throws -> Data? { try lock.withLock { try read(wrapURL) } }

    public func writeBiometricWrap(_ wrap: Data) throws { try lock.withLock { try write(wrap, to: wrapURL) } }

    public func deleteBiometricWrap() throws { try lock.withLock { try remove(wrapURL) } }

    public func deleteAll() throws {
        try lock.withLock {
            for url in [profileURL, syncURL, wrapURL] { try remove(url) }
        }
    }

    private func remove(_ url: URL) throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch let e as NSError where e.domain == NSCocoaErrorDomain && e.code == NSFileNoSuchFileError {
            return
        } catch {
            throw UrkeyError.invalid("storage")
        }
    }

    // MARK: files

    private func read(_ url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch let e as NSError where e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoSuchFileError {
            return nil
        } catch {
            throw UrkeyError.invalid("storage")
        }
    }

    private func write(_ data: Data, to url: URL) throws {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            var options: Data.WritingOptions = [.atomic]
            #if os(iOS)
            options.insert(.completeFileProtectionUnlessOpen)
            #endif
            try data.write(to: url, options: options)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            throw UrkeyError.invalid("storage")
        }
    }
}
