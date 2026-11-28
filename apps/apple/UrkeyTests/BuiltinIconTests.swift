import Foundation
import Testing
import UrkeyAppModel
import UrkeyKit
@testable import Urkey
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// The built-in icon collection (ADR 0026): 24 icons, valid ids, existing symbols, each renders to a
// PNG the item format accepts.

@Test func theCollectionHasValidUniqueIdsAndRealSymbols() {
    #expect(BuiltinIcon.all.count == 24)
    #expect(Set(BuiltinIcon.all.map(\.id)).count == 24)
    for icon in BuiltinIcon.all {
        #expect(ItemEditorModel.isValidBuiltinIconId(icon.id), "\(icon.id)")
        #if os(macOS)
        #expect(NSImage(systemSymbolName: icon.symbol, accessibilityDescription: nil) != nil, "\(icon.symbol)")
        #else
        #expect(UIImage(systemName: icon.symbol) != nil, "\(icon.symbol)")
        #endif
    }
}

@MainActor @Test func everyIconRendersToASmallPng() throws {
    let renderer = SymbolIconRenderer()
    for icon in BuiltinIcon.all {
        let drawn = try #require(renderer.png(forIcon: icon.id), "\(icon.id)")
        let png = try #require(IconNormalizer.normalize(drawn), "\(icon.id)")
        #expect(png.count <= IconNormalizer.maxBytes)
    }
    #expect(renderer.png(forIcon: "nope") == nil)
}
