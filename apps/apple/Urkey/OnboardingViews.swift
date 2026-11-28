import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// Welcome, create account, sign in and recovery (screens.md §3.1 to §3.5, native-ui-refresh.md §6.6).
/// The welcome step is a centred column with **Create an account** as its one prominent button. The
/// form steps are grouped `Form`s with the explanations in section footers.
struct WelcomeView: View {
    @Bindable var model: OnboardingModel

    var body: some View {
        switch model.step {
        case .welcome:
            ScrollView {
                VStack(spacing: Theme.space6) {
                    header(showsTagline: true)
                    choices
                }
                .frame(maxWidth: 400)
                .padding(Theme.space6)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.center)
            .scrollBounceBehavior(.basedOnSize)
        default:
            Form {
                Section { header(showsTagline: false) }.listRowBackground(Color.clear)
                switch model.step {
                case .create: CreateAccountForm(model: model)
                case .signIn: SignInForm(model: model)
                case .recoverKey, .recoverNewPassword: RecoveryForm(model: model)
                case .welcome: EmptyView()
                }
            }
            .formStyle(.grouped)
            .scrollDismissesKeyboardIfAvailable()
        }
    }

    private func header(showsTagline: Bool) -> some View {
        VStack(spacing: Theme.space2) {
            BrandHeader(markSize: showsTagline ? 72 : 56)
            Wordmark(size: showsTagline ? 34 : 28)
                .accessibilityIdentifier("welcome.title")
            if showsTagline {
                Text("A password manager that keeps everything on your devices, encrypted.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var choices: some View {
        VStack(spacing: Theme.space3) {
            Button("Create an account") { model.go(to: .create) }
                .primaryAction()
                .accessibilityIdentifier("welcome.create")
            Button("Sign in on this \(DeviceWord.name)") { model.go(to: .signIn) }
                .buttonStyle(.bordered).controlSize(.large).buttonSizing(.flexible)
                .accessibilityIdentifier("welcome.signIn")
            Button("I lost my master password") { model.go(to: .recoverKey) }
                .linkButtonStyle()
                .padding(.top, Theme.space2)
                .accessibilityIdentifier("welcome.recover")
        }
    }
}

extension View {
    /// Drag the form to hide the keyboard (iOS only).
    @ViewBuilder fileprivate func scrollDismissesKeyboardIfAvailable() -> some View {
        #if os(iOS)
        scrollDismissesKeyboard(.interactively)
        #else
        self
        #endif
    }
}

/// A label on the leading side and the field on the trailing side, as in Settings. At accessibility
/// sizes `LabeledContent` stacks them, so nothing has a fixed width.
private struct FieldRow<Field: View>: View {
    let label: String
    @ViewBuilder let field: Field

    var body: some View {
        LabeledContent(label) { field.multilineTextAlignment(.trailing) }
    }
}

/// Shared pieces of the forms.
private struct FormErrors: View {
    let problem: FormProblem?
    let error: UrkeyError?

    var body: some View {
        if problem != nil || error != nil {
            Section {
                if let problem { Banner(kind: .error, text: problem.message).accessibilityIdentifier("form.problem") }
                if let error { Banner(kind: .error, text: error.message).accessibilityIdentifier("form.error") }
            }
            .listRowBackground(Color.clear)
        }
    }
}

private struct AdvancedServer: View {
    @Bindable var model: OnboardingModel

    var body: some View {
        Section {
            DisclosureGroup("Advanced") {
                FieldRow(label: "Server") {
                    TextField("Default", text: $model.server)
                        .plainTextEntry()
                        .accessibilityIdentifier("form.server")
                }
            }
        } footer: {
            Text("Leave the server empty to use the default.")
        }
    }
}

/// The submit button and the way back: one prominent button per form, the other a link.
private struct FormActions: View {
    let title: String
    let busy: Bool
    let identifier: String
    let submit: () -> Void
    let backTitle: String
    let back: () -> Void

    var body: some View {
        Section {
            Button(title, action: submit)
                .primaryAction()
                .disabled(busy)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier(identifier)
            Button(backTitle, action: back).linkButtonStyle().disabled(busy)
                .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

struct CreateAccountForm: View {
    @Bindable var model: OnboardingModel

    var body: some View {
        Section {
            FieldRow(label: "Email") {
                TextField("name@example.com", text: $model.email)
                    .plainTextEntry(email: true).accessibilityIdentifier("create.email")
            }
            FieldRow(label: "Master password") {
                SecureField("At least 10 characters", text: $model.password)
                    .secretEntry().accessibilityIdentifier("create.password")
            }
            FieldRow(label: "Repeat password") {
                SecureField("Same password", text: $model.confirmPassword)
                    .secretEntry().accessibilityIdentifier("create.confirm")
            }
            FieldRow(label: "This \(DeviceWord.name)") {
                TextField("Name", text: $model.deviceName)
                    .accessibilityIdentifier("create.device")
            }
        } header: {
            Text("Create your account")
        } footer: {
            Text("Your email is used only to sign in. We can't reset your master password: your Recovery Key can.")
        }
        AdvancedServer(model: model)
        FormErrors(problem: model.problem, error: model.error)
        FormActions(
            title: model.isBusy ? "Creating your keys…" : "Create account", busy: model.isBusy,
            identifier: "create.submit", submit: { Task { await model.create() } },
            backTitle: "Back", back: { model.go(to: .welcome) })
    }
}

struct SignInForm: View {
    @Bindable var model: OnboardingModel

    var body: some View {
        Section {
            FieldRow(label: "Email") {
                TextField("name@example.com", text: $model.email)
                    .plainTextEntry(email: true).accessibilityIdentifier("signin.email")
            }
            FieldRow(label: "Secret Key") {
                SecureField("UK1-…", text: $model.secretKeyText)
                    .secretEntry().accessibilityIdentifier("signin.secretKey")
            }
            FieldRow(label: "Master password") {
                SecureField("Master password", text: $model.password)
                    .secretEntry().accessibilityIdentifier("signin.password")
            }
            FieldRow(label: "This \(DeviceWord.name)") {
                TextField("Name", text: $model.deviceName)
                    .accessibilityIdentifier("signin.device")
            }
        } header: {
            Text("Sign in on this \(DeviceWord.name)")
        } footer: {
            VStack(alignment: .leading, spacing: Theme.space1) {
                Text("You need the email, Secret Key and master password from your Emergency Kit.")
                if !model.secretKeyText.isEmpty {
                    Label(
                        model.secretKeyLooksValid ? "Secret Key looks right" : "Keep typing: the check character isn't valid yet",
                        systemImage: model.secretKeyLooksValid ? "checkmark.circle.fill" : "ellipsis.circle")
                        .foregroundStyle(model.secretKeyLooksValid ? Theme.ok : Color.secondary)
                }
            }
        }
        AdvancedServer(model: model)
        FormErrors(problem: model.problem, error: model.error)
        FormActions(
            title: model.isBusy ? "Signing in…" : "Sign in", busy: model.isBusy,
            identifier: "signin.submit", submit: { Task { await model.signIn() } },
            backTitle: "Back", back: { model.go(to: .welcome) })
    }
}

struct RecoveryForm: View {
    @Bindable var model: OnboardingModel

    var body: some View {
        if model.step == .recoverKey {
            Section {
                FieldRow(label: "Email") {
                    TextField("name@example.com", text: $model.email)
                        .plainTextEntry(email: true).accessibilityIdentifier("recover.email")
                }
                FieldRow(label: "Recovery Key") {
                    SecureField("UKR1-…", text: $model.recoveryKeyText)
                        .secretEntry().accessibilityIdentifier("recover.key")
                }
            } header: {
                Text("Recover your account")
            } footer: {
                Text("Enter your email and the Recovery Key from your Emergency Kit.")
            }
            AdvancedServer(model: model)
            FormErrors(problem: model.problem, error: model.error)
            FormActions(
                title: model.isBusy ? "Checking…" : "Continue", busy: model.isBusy,
                identifier: "recover.continue", submit: { Task { await model.beginRecovery() } },
                backTitle: "Back", back: { model.go(to: .welcome) })
        } else {
            Section {
                Banner(kind: .warning, text: "This signs out all your other devices and replaces your Secret Key and Recovery Key.")
            }
            .listRowBackground(Color.clear)
            Section {
                FieldRow(label: "New password") {
                    SecureField("At least 10 characters", text: $model.newPassword)
                        .secretEntry().accessibilityIdentifier("recover.newPassword")
                }
                FieldRow(label: "Repeat password") {
                    SecureField("Same password", text: $model.confirmNewPassword)
                        .secretEntry().accessibilityIdentifier("recover.confirmNewPassword")
                }
            } header: {
                Text("Choose a new master password")
            }
            FormErrors(problem: model.problem, error: model.error)
            FormActions(
                title: model.isBusy ? "Creating new keys…" : "Replace my keys", busy: model.isBusy,
                identifier: "recover.finish", submit: { Task { await model.finishRecovery() } },
                backTitle: "Cancel recovery", back: { Task { await model.cancelRecovery() } })
        }
    }
}
