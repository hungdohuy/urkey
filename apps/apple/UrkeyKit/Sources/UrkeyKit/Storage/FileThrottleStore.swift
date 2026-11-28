import Foundation

/// `unlock-throttle.json` in the vault container (ADR 0025): the attempt counter, versioned, mode 0600.
/// Non-secret. The iOS AutoFill extension writes this one file even though its vault store is
/// read-only, so the app and the extension share one counter; it never holds vault data.
public final class FileThrottleStore: ThrottleStore, @unchecked Sendable {
    private let directory: URL
    private let lock = NSLock()
    private var url: URL { directory.appendingPathComponent("unlock-throttle.json") }

    public init(directory: URL) { self.directory = directory }

    public func read() throws -> ThrottleRecord? {
        try lock.withLock {
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch let e as NSError where e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoSuchFileError {
                return nil
            } catch {
                throw UrkeyError.invalid("throttle file")
            }
            guard let record = try? JSONDecoder().decode(ThrottleRecord.self, from: data),
                record.format == ThrottleRecord.format, record.version == ThrottleRecord.currentVersion,
                record.failures >= 0, record.delaySeconds >= 0, record.delaySeconds.isFinite,
                record.nextAllowedWall.isFinite, record.startUptime.isFinite
            else { throw UrkeyError.invalid("throttle file") }
            return record
        }
    }

    public func write(_ record: ThrottleRecord) throws {
        try lock.withLock {
            do {
                try FileManager.default.createDirectory(
                    at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                var options: Data.WritingOptions = [.atomic]
                #if os(iOS)
                options.insert(.completeFileProtectionUntilFirstUserAuthentication)
                #endif
                try JSONEncoder().encode(record).write(to: url, options: options)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            } catch {
                throw UrkeyError.invalid("storage")
            }
        }
    }

    public func clear() throws {
        try lock.withLock {
            do {
                try FileManager.default.removeItem(at: url)
            } catch let e as NSError where e.domain == NSCocoaErrorDomain && e.code == NSFileNoSuchFileError {
                return
            } catch {
                throw UrkeyError.invalid("storage")
            }
        }
    }
}
