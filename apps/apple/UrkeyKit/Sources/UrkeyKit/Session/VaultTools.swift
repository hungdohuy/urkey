import Foundation
import UrkeyCore

/// Options for a random password (R-ITEM-6).
public struct PasswordOptions: Sendable, Equatable {
    public var length: Int
    public var digits: Bool
    public var symbols: Bool
    public var avoidLookalikes: Bool

    public init(length: Int = 20, digits: Bool = true, symbols: Bool = true, avoidLookalikes: Bool = false) {
        self.length = length
        self.digits = digits
        self.symbols = symbols
        self.avoidLookalikes = avoidLookalikes
    }
}

public struct PassphraseOptions: Sendable, Equatable {
    public var words: Int
    public var separator: String
    public var capitalize: Bool

    public init(words: Int = 6, separator: String = "-", capitalize: Bool = false) {
        self.words = words
        self.separator = separator
        self.capitalize = capitalize
    }
}

/// A generated secret and its strength in bits of entropy.
public struct GeneratedSecret: Sendable, Equatable, CustomReflectable, CustomStringConvertible {
    public let value: String
    public let bits: Double
    public init(value: String, bits: Double) {
        self.value = value
        self.bits = bits
    }
    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
    public var description: String { "GeneratedSecret" }
}

/// The stateless helpers of the core: generators, TOTP preview, parsers. `CoreTools` is the
/// implementation; tests use fakes so view-model tests need no core.
public protocol VaultTools: Sendable {
    func generatePassword(_ options: PasswordOptions) throws -> GeneratedSecret
    func generatePassphrase(_ options: PassphraseOptions) throws -> GeneratedSecret
    func totpPreview(configJSON: String, at date: Date) throws -> TotpCode
    func parseOtpauth(_ uri: String) throws -> JSONValue
    func importSSH(pem: SecretBytes, passphrase: SecretBytes) throws -> JSONValue
    /// Whether `text` is a well-formed Secret Key (format and check character), for live feedback.
    func isValidSecretKey(_ text: String) -> Bool
}

public struct CoreTools: VaultTools {
    public init() {}

    public func generatePassword(_ options: PasswordOptions) throws -> GeneratedSecret {
        let json: JSONValue = .object([
            "length": .number(Double(options.length)), "digits": .bool(options.digits),
            "symbols": .bool(options.symbols), "avoid_lookalikes": .bool(options.avoidLookalikes),
        ])
        return try generated(try map { try UrkeyCore.generatePassword(optionsJson: try json.jsonText()) })
    }

    public func generatePassphrase(_ options: PassphraseOptions) throws -> GeneratedSecret {
        let json: JSONValue = .object([
            "words": .number(Double(options.words)), "separator": .string(options.separator),
            "capitalize": .bool(options.capitalize),
        ])
        return try generated(try map { try UrkeyCore.generatePassphrase(optionsJson: try json.jsonText()) })
    }

    public func totpPreview(configJSON: String, at date: Date) throws -> TotpCode {
        let text = try map { try UrkeyCore.totpPreview(configJson: configJSON, unixSeconds: UInt64(max(date.timeIntervalSince1970, 0))) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(TotpCode.self, from: Data(text.utf8))
    }

    public func parseOtpauth(_ uri: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(try map { try UrkeyCore.parseOtpauth(uri: uri) }.utf8))
    }

    public func importSSH(pem: SecretBytes, passphrase: SecretBytes) throws -> JSONValue {
        let text = try map {
            try pem.withData { pemData in try passphrase.withData { try UrkeyCore.importSsh(pem: pemData, passphrase: $0) } }
        }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    public func isValidSecretKey(_ text: String) -> Bool {
        (try? UrkeyCore.parseSecretKey(text: Data(text.utf8))) != nil
    }

    private func map<T>(_ body: () throws -> T) throws -> T {
        do { return try body() } catch let error as CoreError { throw UrkeyError(error) }
    }

    private func generated(_ json: String) throws -> GeneratedSecret {
        struct Body: Decodable {
            var value: String
            var bits: Double
        }
        guard let body = try? JSONDecoder().decode(Body.self, from: Data(json.utf8)) else {
            throw UrkeyError.invalid("unexpected core output")
        }
        return GeneratedSecret(value: body.value, bits: body.bits)
    }
}
