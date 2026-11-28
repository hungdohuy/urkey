import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// The AutoFill sheet (ios-app.md §6.4, §6.6): unlock, then the logins for the site. Nothing is
/// listed before the unlock. Brand tokens from `Shared/Theme.swift`; no favicons.
struct AutoFillView: View {
    @Bindable var model: AutoFillModel
    @FocusState private var passwordFocused: Bool

    var body: some View {
        VStack(spacing: Theme.space4) {
            header
            switch model.state {
            case .checking, .done:
                ProgressView()
                Spacer(minLength: 0)
            case .needsApp(let refusal):
                Banner(kind: .warning, text: refusal.message).accessibilityIdentifier("autofill.needsApp")
                Spacer(minLength: 0)
            case .locked, .unlocking:
                unlockForm
            case .choosing(let list, let showAll):
                choices(list, showAll: showAll)
            }
        }
        .padding(Theme.space4)
        .task {
            await model.start()
            // Face ID / Touch ID first, once per request (biometric-unlock.md §5); a cancel leaves the
            // password field below.
            await model.promptBiometricsOnce()
        }
        .alert(
            "Fill anyway?",
            isPresented: Binding(get: { model.pendingMismatch != nil }, set: { if !$0 { model.dismissMismatch() } })
        ) {
            Button("Fill anyway", role: .destructive) { Task { await model.confirmMismatch() } }
                .accessibilityIdentifier("autofill.confirmMismatch")
            Button("Cancel", role: .cancel) { model.dismissMismatch() }
        } message: {
            Text(model.mismatchPrompt ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: Theme.space3) {
            BrandMark(size: 36)
            Wordmark(size: 24)
            Spacer()
            Button("Cancel") { Task { await model.cancel() } }
                .linkButtonStyle()
                .touchTarget()
                .accessibilityIdentifier("autofill.cancel")
        }
    }

    private var unlockForm: some View {
        VStack(spacing: Theme.space4) {
            Text(model.requestedHost.isEmpty ? "Unlock UrKey to fill." : "Unlock UrKey to fill for \(model.requestedHost).")
                .font(.callout).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
                .accessibilityIdentifier("autofill.title")
            if let kind = model.biometricKind {
                Button {
                    Task { await model.unlockWithBiometrics() }
                } label: {
                    Label("Unlock with \(kind.displayName)", systemImage: kind == .faceID ? "faceid" : "touchid")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
                .touchTarget()
                .disabled(model.state == .unlocking)
                .accessibilityIdentifier("autofill.biometric")
            }
            if let notice = model.biometricNotice {
                Banner(kind: .warning, text: notice.text).accessibilityIdentifier("autofill.biometric.notice")
            }
            SecureField("Master password", text: $model.password)
                .textFieldStyle(.roundedBorder).secretEntry()
                .focused($passwordFocused)
                .submitsOnReturn { Task { await model.unlock() } }
                .accessibilityIdentifier("autofill.password")
            if let error = model.error {
                Banner(kind: .error, text: error.message).accessibilityIdentifier("autofill.error")
            }
            Button(model.state == .unlocking ? "Unlocking…" : "Unlock") { Task { await model.unlock() } }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(model.state == .unlocking)
                .accessibilityIdentifier("autofill.unlock")
            Spacer(minLength: 0)
        }
        // With a biometric on offer the keyboard would cover its prompt: focus the field only without one.
        .onAppear { passwordFocused = model.biometricKind == nil }
    }

    @ViewBuilder
    private func choices(_ list: [AutoFillChoice], showAll: Bool) -> some View {
        if let error = model.error { Banner(kind: .error, text: error.message) }
        if showAll {
            HStack {
                TextField("Search logins", text: $model.query)
                    .textFieldStyle(.roundedBorder).plainTextEntry()
                    .onChange(of: model.query) { Task { await model.search() } }
                    .accessibilityIdentifier("autofill.search")
                Button("Matches") { model.showMatches() }
                    .linkButtonStyle().touchTarget().accessibilityIdentifier("autofill.showMatches")
            }
        } else if list.isEmpty {
            let site = model.requestedHost.isEmpty ? "this site" : model.requestedHost
            Text("No saved login for \(site). Open UrKey to sync.")
                .font(.callout).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
                .accessibilityIdentifier("autofill.noMatches")
        }
        List(list) { choice in
            Button { Task { await model.pick(choice) } } label: { row(choice) }
                .accessibilityIdentifier("autofill.row.\(choice.id)")
        }
        .listStyle(.plain)
        .accessibilityIdentifier("autofill.list")
        if !showAll {
            Button("Show all logins") { Task { await model.showAllLogins() } }
                .linkButtonStyle().touchTarget().accessibilityIdentifier("autofill.showAll")
        }
    }

    private func row(_ choice: AutoFillChoice) -> some View {
        VStack(alignment: .leading, spacing: Theme.space1) {
            Text(choice.title).font(.body.weight(.semibold)).foregroundStyle(Theme.text1)
            Text(choice.username.isEmpty ? "No user name" : choice.username)
                .font(.callout).foregroundStyle(Theme.text2)
            if !choice.host.isEmpty {
                Text(choice.host).font(.caption).foregroundStyle(Theme.text3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .touchTarget()
    }
}
