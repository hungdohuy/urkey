import SwiftUI

/// Returns to the item list after the open item or editor is gone (delete, cancel). A no-op where
/// the three columns show side by side; on iPhone it pops the detail column (ios-app.md §5.1).
private struct PopToListKey: EnvironmentKey {
    static let defaultValue: @MainActor () -> Void = {}
}

extension EnvironmentValues {
    var popToList: @MainActor () -> Void {
        get { self[PopToListKey.self] }
        set { self[PopToListKey.self] = newValue }
    }
}
