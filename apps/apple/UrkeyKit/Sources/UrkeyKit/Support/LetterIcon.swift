import Foundation

/// The generated letter tile shown for a login without an icon (ADR 0026): display only, computed from
/// the title each time, never stored in the item, so it follows later title edits.
public enum LetterIcon {
    /// The first letter or digit of the trimmed title, capitalised; `nil` when there is none (the type
    /// glyph is shown then, never a "?").
    public static func letter(forTitle title: String) -> String? {
        for character in title.trimmingCharacters(in: .whitespacesAndNewlines) where character.isLetter || character.isNumber {
            return String(String(character).uppercased().first ?? character)
        }
        return nil
    }

    /// A stable index below `count` for the tint: FNV-1a over the lower-cased, trimmed title, so the same
    /// title always gets the same colour (on every launch and every device).
    public static func tintIndex(forTitle title: String, count: Int) -> Int {
        guard count > 0 else { return 0 }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return Int(hash % UInt64(count))
    }
}
