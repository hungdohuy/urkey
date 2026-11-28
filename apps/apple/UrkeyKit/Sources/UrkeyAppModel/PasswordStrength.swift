import Foundation

/// A rough strength estimate of a password the user can already see (the revealed value in the item
/// view). Length times the size of the character classes used: it assumes random characters, so it
/// over-rates words and patterns; the generator's own figure comes from the Rust core and is exact.
/// Pure and local, and never stores or logs the value. Same thresholds as `GeneratorModel.Strength`.
public enum PasswordStrength {
    public static func bits(of password: String) -> Double {
        guard !password.isEmpty else { return 0 }
        var pool = 0
        let scalars = password.unicodeScalars
        if scalars.contains(where: { ("a"..."z").contains($0) }) { pool += 26 }
        if scalars.contains(where: { ("A"..."Z").contains($0) }) { pool += 26 }
        if scalars.contains(where: { ("0"..."9").contains($0) }) { pool += 10 }
        if scalars.contains(where: { $0.isASCII && !CharacterSet.alphanumerics.contains($0) }) { pool += 33 }
        if scalars.contains(where: { !$0.isASCII }) { pool += 64 }
        // Repeated characters add little: count each distinct character once more fully, the rest at a quarter.
        let distinct = Set(scalars).count
        let effective = Double(distinct) + 0.25 * Double(scalars.count - distinct)
        return effective * log2(Double(max(pool, 2)))
    }

    public static func strength(of password: String) -> GeneratorModel.Strength? {
        guard !password.isEmpty else { return nil }
        switch bits(of: password) {
        case ..<40: return .weak
        case ..<60: return .fair
        case ..<90: return .strong
        default: return .excellent
        }
    }

    /// 0...1 for a gauge (saturates at 90 bits, "Excellent").
    public static func fraction(of password: String) -> Double { min(bits(of: password) / 90, 1) }
}

/// Parses the item timestamps of the core (RFC 3339, with or without fractional seconds).
public enum ItemTimestamp {
    public static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}
