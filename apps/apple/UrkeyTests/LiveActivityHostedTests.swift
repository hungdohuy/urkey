import Foundation
import Testing
@testable import Urkey

// The copy countdown Live Activity (docs/ux/live-activity.md). App-hosted, iOS only: the extension is
// embedded and declared, the app supports Live Activities, and what travels to the lock screen is
// only the kind of copy and two dates.

#if os(iOS)
@Test func theLiveActivityExtensionIsEmbeddedAndDeclaredAsAWidget() throws {
    let url = try #require(Bundle.main.builtInPlugInsURL?.appendingPathComponent("UrkeyLiveActivity.appex"))
    let bundle = try #require(Bundle(url: url), "UrkeyLiveActivity.appex is not embedded in the app")
    #expect(bundle.bundleIdentifier == "dev.urkey.app.liveactivity")
    let ext = try #require(bundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any])
    #expect(ext["NSExtensionPointIdentifier"] as? String == "com.apple.widgetkit-extension")
    // No vault, server or shared-container settings: the extension holds no secret.
    for key in ["URKEY_API_ORIGIN", "URKEY_KEYCHAIN_GROUP", "URKEY_APP_GROUP", "NSAppTransportSecurity"] {
        #expect(bundle.object(forInfoDictionaryKey: key) == nil, "\(key) must not be in the extension")
    }
    #expect(Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool == true)
}

@Test func theActivityStateCarriesOnlyTheKindAndTwoDates() throws {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let state = CopyCountdownAttributes.ContentState(kind: .password, startDate: start, endDate: start.addingTimeInterval(30))
    let json = try #require(
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
    #expect(Set(json.keys) == ["kind", "startDate", "endDate"])
    #expect(json["kind"] as? String == "password")
    #expect(state.interval.upperBound.timeIntervalSince(state.interval.lowerBound) == 30)
}

@Test func theHeadlinesAreGeneric() {
    #expect(CopyCountdownKind.password.headline == "Password copied")
    #expect(CopyCountdownKind.oneTimeCode.headline == "One-time code copied")
    #expect(CopyCountdownKind.other.headline == "Copied")
}

@Test @MainActor func theClearNowIntentCallsTheAppAndDoesNothingWithoutIt() async throws {
    var cleared = 0
    CopyCountdownBridge.clearNow = nil
    _ = try await ClearCopiedIntent().perform()
    #expect(cleared == 0)
    CopyCountdownBridge.clearNow = { cleared += 1 }
    _ = try await ClearCopiedIntent().perform()
    #expect(cleared == 1)
    CopyCountdownBridge.clearNow = nil
}
#endif
