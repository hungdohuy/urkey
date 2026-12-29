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

// The built-in icon collection (ADR 0026): 24 icons, valid ids, existing drawings, each renders to a
// PNG the item format accepts.

@Test func theCollectionHasValidUniqueIdsAndRealDrawings() {
    #expect(BuiltinIcon.all.count == 24)
    #expect(Set(BuiltinIcon.all.map(\.id)).count == 24)
    for icon in BuiltinIcon.all {
        #expect(ItemEditorModel.isValidBuiltinIconId(icon.id), "\(icon.id)")
        #if os(macOS)
        #expect(NSImage(named: icon.asset) != nil, "\(icon.asset)")
        #else
        #expect(UIImage(named: icon.asset) != nil, "\(icon.asset)")
        #endif
    }
}

/// Every meaning in `AppIcon` has its drawing in the app (`scripts/brand/lucide-icons.mjs` writes them).
@Test func everyAppIconIsInTheApp() {
    for icon in AppIcon.allCases {
        #if os(macOS)
        #expect(NSImage(named: icon.asset) != nil, "\(icon.asset)")
        #else
        #expect(UIImage(named: icon.asset) != nil, "\(icon.asset)")
        #endif
    }
}

/// About shows the icons' license from a file inside the app.
@Test func theIconLicenseIsInTheApp() {
    #expect(LicensesView.load().contains { $0.contains("Lucide Icons") })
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
