#if os(macOS)
import Darwin
import Foundation
import Security

/// `ApplicationIdentifying` on macOS. Works inside the App Sandbox: `sysctl` gives the parent chain and
/// `proc_pidpath` the paths; Security.framework checks the running code. Anything that fails to
/// check out gives `nil`, which means "ask", never "allow".
public struct MacApplicationIdentifier: ApplicationIdentifying {
    public init() {}

    public func application(startingProcess pid: UInt32) -> SSHApplication? {
        guard let first = Int32(exactly: pid), let top = Self.topProcess(from: first),
            let path = Self.path(of: top)
        else { return nil }
        var code: SecCode?
        let attributes = [kSecGuestAttributePid: top] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else { return nil }
        var onDisk: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &onDisk) == errSecSuccess, let onDisk,
            let identity = Self.identity(of: onDisk, check: { SecCodeCheckValidity(code, [], $0) == errSecSuccess })
        else { return nil }
        return Self.application(path: path, identity: identity)
    }

    public func application(at url: URL) -> SSHApplication? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        // The bundle's resources are not hashed here (slow for large apps): what counts is the check of
        // the running code at each request.
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources)
        guard let identity = Self.identity(of: code, check: { SecStaticCodeCheckValidity(code, flags, $0) == errSecSuccess })
        else { return nil }
        return Self.application(path: url.path, identity: identity)
    }

    /// Apple's own command line tools (`zsh`, `ssh`, `python3`) are not applications: approving one would
    /// approve everything that runs through it.
    static func application(path: String, identity: SSHAppIdentity) -> SSHApplication? {
        if let bundle = outermostBundle(in: path) {
            let name = ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
            return SSHApplication(name: name, path: bundle, identity: identity)
        }
        guard identity.signer != "apple" else { return nil }
        return SSHApplication(name: (path as NSString).lastPathComponent, path: path, identity: identity)
    }

    /// `/Applications/A.app` for `/Applications/A.app/Contents/Helpers/B.app/Contents/MacOS/B`.
    static func outermostBundle(in path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard let index = parts.firstIndex(where: { $0.lowercased().hasSuffix(".app") && $0.count > 4 }) else { return nil }
        return parts[...index].joined(separator: "/")
    }

    // MARK: processes

    /// The last process before `launchd` in the parent chain of `pid`.
    static func topProcess(from pid: Int32, parent: (Int32) -> Int32? = Self.parent) -> Int32? {
        guard pid > 1 else { return nil }
        var current = pid
        for _ in 0..<64 {
            guard let next = parent(current) else { return nil }
            if next <= 1 { return current }
            current = next
        }
        return nil
    }

    private static func parent(of pid: Int32) -> Int32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    private static func path(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    // MARK: signatures

    /// Reads who signed `code` and has `check` verify exactly that. The identifier and team come from the
    /// signature itself, so without the check they would only be claims.
    private static func identity(of code: SecStaticCode, check: (SecRequirement) -> Bool) -> SSHAppIdentity? {
        var raw: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &raw) == errSecSuccess,
            let info = raw as? [CFString: Any], let identifier = info[kSecCodeInfoIdentifier] as? String,
            isPlain(identifier)
        else { return nil }
        if let rule = requirement("identifier \"\(identifier)\" and anchor apple"), check(rule) { return .apple(identifier) }
        // Security.framework refuses a signature whose team id is not the certificate's.
        if let team = info[kSecCodeInfoTeamIdentifier] as? String, isPlain(team),
            let rule = requirement("identifier \"\(identifier)\" and anchor apple generic"), check(rule)
        { return .team(team, identifier) }
        if let hash = info[kSecCodeInfoUnique] as? Data {
            let hex = hash.map { String(format: "%02x", $0) }.joined()
            if let rule = requirement("cdhash H\"\(hex)\""), check(rule) { return .build(hex, identifier) }
        }
        return nil
    }

    /// The text goes into a requirement: only characters that cannot end the quoted string.
    static func isPlain(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 255
            && text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || " .-_+".unicodeScalars.contains($0)) }
    }

    private static func requirement(_ text: String) -> SecRequirement? {
        var rule: SecRequirement?
        return SecRequirementCreateWithString(text as CFString, [], &rule) == errSecSuccess ? rule : nil
    }
}
#endif
