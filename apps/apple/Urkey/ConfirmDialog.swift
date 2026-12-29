import SwiftUI

extension View {
    /// The one confirmation of the app (docs/ux/ui-language.md §3): a question that names the thing, what is lost, a
    /// button that repeats the action, and a way back. Every "are you sure?" goes through here. An alert, not a
    /// `confirmationDialog`: on iOS 26 that is a bubble without the way back.
    func confirmDialog(
        _ question: String, isPresented: Binding<Bool>, message: String,
        confirm: String, destructive: Bool = true, cancel: String = "Cancel", action: @escaping () -> Void
    ) -> some View {
        alert(Text(verbatim: question), isPresented: isPresented) {
            Button(confirm, role: destructive ? .destructive : nil, action: action)
            Button(cancel, role: .cancel) {}
        } message: {
            Text(verbatim: message)
        }
    }
}

/// What removing the account from this device costs, in Settings, on the lock screen and after a removal.
@MainActor enum RemoveAccountText {
    static var title: String { "Remove this account from this \(DeviceWord.name)?" }
    static var button: String { "Remove account from this \(DeviceWord.name)" }
    static let confirm = "Remove account"
    static var message: String {
        "Everything UrKey saved on this \(DeviceWord.name) is deleted. Changes that did not sync are lost. The vault stays on the server and your other devices."
    }
}
