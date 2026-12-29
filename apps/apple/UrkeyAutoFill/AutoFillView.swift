import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// The AutoFill sheet (ios-app.md §6.4, §6.6; native-ui-refresh.md §5.8): unlock, then the logins for the
/// site. Nothing is listed before the unlock. A navigation stack inside the system's sheet: the system
/// draws the sheet and bar materials, nothing here paints a background. The title is a fixed string and
/// the subtitle is the host the system asked for, never vault data. No brand header, no favicons.
struct AutoFillView: View {
    @Bindable var model: AutoFillModel
    @FocusState private var passwordFocused: Bool

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(title)
                .navigationSubtitle(model.requestedHost)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { Task { await model.cancel() } }
                            .accessibilityIdentifier("autofill.cancel")
                    }
                }
        }
        .task {
            await model.start()
            // Face ID / Touch ID first, once per request (biometric-unlock.md §5); a cancel leaves the
            // password field below.
            await model.promptBiometricsOnce()
        }
        .alert(
            "Fill on a different website?",
            isPresented: Binding(get: { model.pendingMismatch != nil }, set: { if !$0 { model.dismissMismatch() } })
        ) {
            Button("Fill anyway", role: .destructive) { Task { await model.confirmMismatch() } }
                .accessibilityIdentifier("autofill.confirmMismatch")
            Button("Cancel", role: .cancel) { model.dismissMismatch() }
        } message: {
            Text(model.mismatchPrompt ?? "")
        }
    }

    private var title: String {
        switch model.state {
        case .locked, .unlocking: "Unlock UrKey"
        case .choosing: "Choose a login"
        default: "UrKey"
        }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .checking, .done:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .needsApp(let refusal):
            Form {
                Section { Banner(kind: .warning, text: refusal.message).accessibilityIdentifier("autofill.needsApp") }
                    .listRowBackground(Color.clear)
            }
            .formStyle(.grouped)
        case .locked, .unlocking:
            unlockForm
        case .choosing(let list, let showAll):
            choices(list, showAll: showAll)
        }
    }

    private var unlockForm: some View {
        Form {
            Section {
                let biometric = model.biometricKind
                if let kind = biometric {
                    Button {
                        Task { await model.unlockWithBiometrics() }
                    } label: {
                        Label("Unlock with \(kind.displayName)", systemImage: kind == .faceID ? "faceid" : "touchid")
                            .frame(maxWidth: .infinity)
                    }
                    .primaryAction()
                    .disabled(model.state == .unlocking)
                    .accessibilityIdentifier("autofill.biometric")
                    .listRowBackground(Color.clear)
                }
                if let notice = model.biometricNotice {
                    Banner(kind: .warning, text: notice.text).accessibilityIdentifier("autofill.biometric.notice")
                        .listRowBackground(Color.clear)
                }
            } header: {
                Text(model.requestedHost.isEmpty ? "Unlock UrKey to fill." : "Unlock UrKey to fill for \(model.requestedHost).")
                    .textCase(nil).font(.callout)
                    .accessibilityIdentifier("autofill.title")
            }
            Section {
                SecureField("Master password", text: $model.password)
                    .secretEntry()
                    .focused($passwordFocused)
                    .submitsOnReturn { Task { await model.unlock() } }
                    .disabled(model.throttle.isThrottled)
                    .accessibilityIdentifier("autofill.password")
                ThrottleNotice(countdown: model.throttle, identifier: "autofill.throttle.message")
                    .listRowBackground(Color.clear)
                if let error = model.error {
                    Banner(kind: .error, text: error.message).accessibilityIdentifier("autofill.error")
                        .listRowBackground(Color.clear)
                }
            }
            Section {
                Button(model.state == .unlocking ? "Unlocking…" : "Unlock") { Task { await model.unlock() } }
                    .modifier(UnlockStyle(prominent: model.biometricKind == nil))
                    .disabled(model.state == .unlocking || model.throttle.isThrottled)
                    .accessibilityIdentifier("autofill.unlock")
                    .listRowBackground(Color.clear)
            }
        }
        .formStyle(.grouped)
        // With a biometric on offer the keyboard would cover its prompt: focus the field only without one.
        .onAppear { passwordFocused = model.biometricKind == nil }
    }

    @ViewBuilder
    private func choices(_ list: [AutoFillChoice], showAll: Bool) -> some View {
        List {
            if let error = model.error {
                Section { Banner(kind: .error, text: error.message) }.listRowBackground(Color.clear)
            }
            if !showAll && list.isEmpty {
                let site = model.requestedHost.isEmpty ? "this site" : model.requestedHost
                Section {
                    VStack(spacing: Theme.space2) {
                        Illustration(.autofillEmpty, size: 128)
                        Text("No saved login for \(site). Open UrKey to sync.")
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            .accessibilityIdentifier("autofill.noMatches")
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            Section {
                ForEach(list) { choice in
                    Button { Task { await model.pick(choice) } } label: { row(choice) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("autofill.row.\(choice.id)")
                }
            }
            .accessibilityIdentifier("autofill.list")
            Section {
                if showAll {
                    Button("Show matching logins") { model.showMatches() }.accessibilityIdentifier("autofill.showMatches")
                } else {
                    Button("Show all logins") { Task { await model.showAllLogins() } }
                        .accessibilityIdentifier("autofill.showAll")
                }
            }
        }
        .listStyle(.insetGrouped)
        .modifier(AutoFillSearch(enabled: showAll, model: model))
    }

    private func row(_ choice: AutoFillChoice) -> some View {
        VStack(alignment: .leading, spacing: Theme.space1) {
            Text(choice.title).font(.body.weight(.semibold)).foregroundStyle(.primary)
            Text(choice.username.isEmpty ? "No user name" : choice.username)
                .font(.callout).foregroundStyle(.secondary)
            if !choice.host.isEmpty {
                Text(choice.host).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Unlock is the one prominent button only when no biometric button is offered.
private struct UnlockStyle: ViewModifier {
    let prominent: Bool

    func body(content: Content) -> some View {
        if prominent {
            content.primaryAction()
        } else {
            content.buttonStyle(.bordered).controlSize(.large).buttonSizing(.flexible)
        }
    }
}

/// The system search field for "Show all logins"; the query is not stored anywhere.
private struct AutoFillSearch: ViewModifier {
    let enabled: Bool
    @Bindable var model: AutoFillModel

    func body(content: Content) -> some View {
        if enabled {
            content
                .searchable(text: $model.query, prompt: "Search logins")
                .onChange(of: model.query) { Task { await model.search() } }
        } else {
            content
        }
    }
}
