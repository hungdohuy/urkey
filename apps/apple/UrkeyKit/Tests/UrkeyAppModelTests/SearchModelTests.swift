import Foundation
import Testing
@testable import UrkeyAppModel
@testable import UrkeyKit

// The Search tab model (native-ui-refresh.md §5.3, risk R6).

@MainActor private func searchHarness() async throws -> (Harness, VaultModel, SearchModel) {
    let h = await Harness.unlocked()
    h.data.items = [summary("1", "Bank"), summary("2", "Apple"), summary("3", "Work")]
    await h.app.vault?.reload()
    let vault = try #require(h.app.vault)
    return (h, vault, vault.searchModel())
}

@Test @MainActor func theSearchQueryIsIndependentOfTheVaultFilterAndList() async throws {
    let (h, vault, search) = try await searchHarness()
    vault.filter = .favorites
    h.data.searchIds = ["2", "1"]
    search.query = "a"
    await search.refresh()
    #expect(search.results.map(\.id) == ["2", "1"], "sorted by title, whatever the Vault filter")
    #expect(vault.query.isEmpty, "the Vault list has no query")
    #expect(vault.visibleItems.isEmpty, "and the Vault list is not filtered by it")
}

@Test @MainActor func aBlankQueryHasNoResults() async throws {
    let (h, _, search) = try await searchHarness()
    h.data.searchIds = ["1"]
    search.query = "ba"
    await search.refresh()
    #expect(search.hasQuery && search.results.count == 1)
    search.query = "   "
    await search.refresh()
    #expect(!search.hasQuery && search.results.isEmpty)
}

@Test @MainActor func lockingForgetsTheQueryAndTheResults() async throws {
    let (h, _, search) = try await searchHarness()
    h.data.searchIds = ["1"]
    search.query = "bank"
    await search.refresh()
    #expect(search.results.count == 1)
    h.app.lock()
    #expect(search.query.isEmpty && search.results.isEmpty, "no query or result survives a lock")
}

@Test @MainActor func openingAResultUsesTheOneOpenItemSlotAndClosingReleasesIt() async throws {
    let (h, vault, search) = try await searchHarness()
    h.data.searchIds = ["1"]
    search.query = "bank"
    await search.refresh()
    await search.open("1")
    #expect(vault.detail?.id == "1")
    // Another result replaces it: never two decrypted items at once.
    await search.open("2")
    #expect(vault.detail?.id == "2")
    // Leaving the tab closes the item (and an editor opened from it).
    search.closeItem()
    #expect(vault.detail == nil && vault.editor == nil)
}

@Test @MainActor func theGeneratorNamesItsStrength() async {
    let h = await Harness.unlocked()
    let model = h.app.vault?.generatorModel()
    #expect(model?.strength == nil, "nothing before a value exists")
    model?.generate()   // the fake makes 120 bits
    #expect(model?.strength == .excellent)
}
