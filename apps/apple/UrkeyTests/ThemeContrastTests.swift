import Foundation
import Testing
@testable import Urkey

// Contrast of the palette (native-ui-refresh.md A1, §6.2), recomputed from the hex values with the WCAG
// formula, in both appearances: text pairs at least 4.5:1, icon and glyph pairs at least 3:1.
// App-hosted: `ThemeHex` belongs to the app target.

private func channel(_ value: UInt32) -> Double {
    let c = Double(value) / 255
    return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
}

private func luminance(_ rgb: UInt32) -> Double {
    0.2126 * channel((rgb >> 16) & 0xFF) + 0.7152 * channel((rgb >> 8) & 0xFF) + 0.0722 * channel(rgb & 0xFF)
}

private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
    let (x, y) = (luminance(a), luminance(b))
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
}

struct Pair: CustomTestStringConvertible {
    var testDescription: String { name }
    let name: String
    let foreground: HexPair
    let background: HexPair
    let minimum: Double
}

private let text = 4.5
private let icon = 3.0

let contrastPairs: [Pair] = [
    // Item-type tiles: the glyph on each tint (the A1 fix: navy on the dark tints).
    Pair(name: "glyph on login tint", foreground: ThemeHex.typeGlyph, background: ThemeHex.typeLogin, minimum: icon),
    Pair(name: "glyph on note tint", foreground: ThemeHex.typeGlyph, background: ThemeHex.typeNote, minimum: icon),
    Pair(name: "glyph on SSH tint", foreground: ThemeHex.typeGlyph, background: ThemeHex.typeSSH, minimum: icon),
    Pair(name: "glyph on unknown tint", foreground: ThemeHex.typeGlyph, background: ThemeHex.typeUnknown, minimum: icon),
    // Letter tiles (ADR 0026): the letter on every tint it can get, in both appearances.
    Pair(name: "letter on ok tint", foreground: ThemeHex.typeGlyph, background: ThemeHex.ok, minimum: icon),
    Pair(name: "letter on danger tint", foreground: ThemeHex.typeGlyph, background: ThemeHex.danger, minimum: icon),
    // Type tints as icons on the grouped list background.
    Pair(name: "login tint on surface", foreground: ThemeHex.typeLogin, background: ThemeHex.surface1, minimum: icon),
    // Text on surfaces.
    Pair(name: "text 1 on surface 0", foreground: ThemeHex.text1, background: ThemeHex.surface0, minimum: text),
    Pair(name: "text 1 on surface 1", foreground: ThemeHex.text1, background: ThemeHex.surface1, minimum: text),
    Pair(name: "text 2 on surface 0", foreground: ThemeHex.text2, background: ThemeHex.surface0, minimum: text),
    Pair(name: "text 2 on surface 1", foreground: ThemeHex.text2, background: ThemeHex.surface1, minimum: text),
    Pair(name: "text 3 on surface 0", foreground: ThemeHex.text3, background: ThemeHex.surface0, minimum: text),
    Pair(name: "accent on surface 0", foreground: ThemeHex.accent, background: ThemeHex.surface0, minimum: text),
    Pair(name: "accent on surface 1", foreground: ThemeHex.accent, background: ThemeHex.surface1, minimum: text),
    Pair(name: "text on accent", foreground: ThemeHex.accentText, background: ThemeHex.accent, minimum: text),
    // Banners: state colour on its tinted fill.
    Pair(name: "ok on its fill", foreground: ThemeHex.ok, background: ThemeHex.okBackground, minimum: text),
    Pair(name: "warning on its fill", foreground: ThemeHex.warn, background: ThemeHex.warnBackground, minimum: text),
    Pair(name: "danger on its fill", foreground: ThemeHex.danger, background: ThemeHex.dangerBackground, minimum: text),
]

@Test(arguments: contrastPairs) func everyPairKeepsItsContrastInBothAppearances(pair: Pair) {
    let light = contrast(pair.foreground.light, pair.background.light)
    let dark = contrast(pair.foreground.dark, pair.background.dark)
    #expect(light >= pair.minimum, "\(pair.name), light: \(light)")
    #expect(dark >= pair.minimum, "\(pair.name), dark: \(dark)")
}

@Test func theGlyphIsNavyOnTheDarkTintsAndWhiteOnTheLightOnes() {
    #expect(ThemeHex.typeGlyph.dark == 0x03122E)
    #expect(ThemeHex.typeGlyph.light == 0xFFFFFF)
}
