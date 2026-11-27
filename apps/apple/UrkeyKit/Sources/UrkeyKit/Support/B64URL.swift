import Foundation

/// Base64url without padding (RFC 4648 §5): the encoding of every id and binary field on the wire.
public enum B64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Returns `nil` for anything that is not valid unpadded base64url.
    public static func decode(_ string: String) -> Data? {
        guard string.utf8.allSatisfy({ Self.alphabet.contains($0) }), string.utf8.count % 4 != 1 else {
            return nil
        }
        var s = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        s += String(repeating: "=", count: (4 - s.utf8.count % 4) % 4)
        return Data(base64Encoded: s)
    }

    private static let alphabet = Set(
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_".utf8)
}
