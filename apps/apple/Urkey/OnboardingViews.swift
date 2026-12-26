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
                    if model.hasUnreadableVault { UnreadableVault(model: model) } else { choices }
                }
                .frame(maxWidth: 400)
                .padding(Theme.space6)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.center)
            .scrollBounceBehavior(.basedOnSize)
            // An inset, not an overlay: in a small window or with large text it never covers a button.
            .safeAreaInset(edge: .bottom, alignment: Self.versionAlignment, spacing: 0) {
                Text("Version \(AppVersion.short)")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, Theme.space4).padding(.bottom, Theme.space3)
                    .accessibilityIdentifier("welcome.version")
            }
            .task { await model.refreshServerInfo() }
        default:
            #if os(macOS)
            // A centred column, not a grouped list: real bordered fields, no card chrome.
            MacColumn {
                VStack(spacing: Theme.space4) {
                    header(showsTagline: false)
                    switch model.step {
                    case .create: CreateAccountForm(model: model)
                    case .createDeviceOnly: CreateDeviceOnlyForm(model: model)
                    case .signIn: SignInForm(model: model)
                    case .recoverKey, .recoverNewPassword: RecoveryForm(model: model)
                    case .welcome: EmptyView()
                    }
                }
            }
            #else
            Form {
                Section { header(showsTagline: false) }.listRowBackground(Color.clear)
                switch model.step {
                case .create: CreateAccountForm(model: model)
                case .signIn: SignInForm(model: model)
                case .recoverKey, .recoverNewPassword: RecoveryForm(model: model)
                case .welcome, .createDeviceOnly: EmptyView()   // device-only: the Mac app only
                }
            }
            .formStyle(.grouped)
            .scrollDismissesKeyboardIfAvailable()
            #endif
        }
    }

    /// The window's corner on the Mac, the middle on iPhone and iPad (owner request).
    private static var versionAlignment: HorizontalAlignment {
        #if os(macOS)
        .trailing
        #else
        .center
        #endif
    }

    private func header(showsTagline: Bool) -> some View {
        VStack(spacing: Theme.space2) {
            // One picture per screen, never beside the brand mark (brand.md §5): the welcome and the
            // sign-in ("sync your vault to this device"), create and recovery steps each show their own.
            if showsTagline {
                Illustration(.welcome)
            } else if model.step == .signIn {
                Illustration(.sync, size: 112)
            } else if model.step == .create || model.step == .createDeviceOnly {
                Illustration(.create, size: 112)
            } else {
                Illustration(.recovery, size: 112)   // Recovery Key and the new master password
            }
            Wordmark(size: showsTagline ? 34 : 28)
                .accessibilityIdentifier("welcome.title")
            if showsTagline {
                Text("A password manager that keeps everything on your devices, encrypted.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// ADR 0027 §4: an UrKey server has no sign-up. Its administrator gives each user a one-time
    /// setup code, so the welcome offers Sign in first and "Use a setup code" for the first device.
    /// Only a server in open mode (local development) offers "Create an account".
    @ViewBuilder private var choices: some View {
        VStack(spacing: Theme.space3) {
            if model.accountCreation == .open {
                Button("Create an account") { model.startCreate(withSetupCode: false) }
                    .primaryAction()
                    .accessibilityIdentifier("welcome.create")
                Button("Sign in on this \(DeviceWord.name)") { model.go(to: .signIn) }
                    .buttonStyle(.bordered).controlSize(.large).buttonSizing(.flexible)
                    .accessibilityIdentifier("welcome.signIn")
            } else {
                Button("Sign in on this \(DeviceWord.name)") { model.go(to: .signIn) }
                    .primaryAction()
                    .accessibilityIdentifier("welcome.signIn")
                Button("First time? Use a setup code") { model.startCreate(withSetupCode: true) }
                    .buttonStyle(.bordered).controlSize(.large).buttonSizing(.flexible)
                    .accessibilityIdentifier("welcome.setupCode")
            }
            #if os(macOS)
            Button("No server? Keep it on this Mac only") { model.go(to: .createDeviceOnly) }
                .buttonStyle(.bordered).controlSize(.large).buttonSizing(.flexible)
                .accessibilityIdentifier("welcome.deviceOnly")
            #endif
            Button("I lost my master password") { model.go(to: .recoverKey) }
                .linkButtonStyle()
                .padding(.top, Theme.space2)
                .accessibilityIdentifier("welcome.recover")
        }
    }
}

/// A vault is saved here but could not be read (damaged, or written by a newer UrKey). Nothing else is
/// offered, so nothing can replace it by accident.
private struct UnreadableVault: View {
    let model: OnboardingModel
    @State private var confirmDelete = false

    var body: some View {
        VStack(spacing: Theme.space3) {
            Banner(kind: .warning, text: "UrKey found a vault on this \(DeviceWord.name) but can't read it. A newer version may have made it: update UrKey, then try again. Nothing was changed.")
                .accessibilityIdentifier("welcome.unreadable")
            if let error = model.error { Banner(kind: .error, text: error.message) }
            Button("Try again") { Task { await model.retryUnreadableVault() } }
                .primaryAction().accessibilityIdentifier("welcome.unreadable.retry")
            Button("Delete the saved vault…") { confirmDelete = true }
                .linkButtonStyle().accessibilityIdentifier("welcome.unreadable.delete")
        }
        .confirmationDialog("Delete the vault saved on this \(DeviceWord.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete it", role: .destructive) { Task { await model.discardUnreadableVault() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("If it was kept on this \(DeviceWord.name) only, this is its only copy and can't be undone. A vault on a server stays there.")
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
    let error: String?

    var body: some View {
        if problem != nil || error != nil {
            Section {
                if let problem { Banner(kind: .error, text: problem.message).accessibilityIdentifier("form.problem") }
                if let error { Banner(kind: .error, text: error).accessibilityIdentifier("form.error") }
            }
            .listRowBackground(Color.clear)
        }
    }
}

/// "Use my own server" (self-hosting, ADR 0018), last in a form: the app was built with a server, so
/// most people never need this. The address is checked when the user leaves the field.
private struct ServerField: View {
    @Bindable var model: OnboardingModel
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            #if os(macOS)
            Toggle("Use my own server", isOn: $model.usesOwnServer).accessibilityIdentifier("form.ownServer")
            if model.usesOwnServer {
                field.textFieldStyle(.roundedBorder)
                note
            }
            #else
            Section {
                Toggle("Use my own server", isOn: $model.usesOwnServer).accessibilityIdentifier("form.ownServer")
                if model.usesOwnServer { FieldRow(label: "Server address") { field } }
            } footer: {
                if model.usesOwnServer { note }
            }
            #endif
        }
        .onChange(of: focused) { _, now in if !now { Task { await model.checkServer() } } }
        .onChange(of: model.usesOwnServer) { _, on in
            focused = on
            if !on { Task { await model.checkServer() } }   // what the built-in server wants, again
        }
    }

    private var field: some View {
        TextField("Server address", text: $model.server, prompt: Text(verbatim: "https://api.example.com"))
            .plainTextEntry(url: true)
            .focused($focused)
            .accessibilityIdentifier("form.server")
    }

    private var note: some View {
        let note = model.serverNote
        return Label {
            Text(verbatim: note.text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            if let good = note.isGood { Image(systemName: good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill") }
        }
        .font(.caption)
        .foregroundStyle(note.isGood == true ? Theme.ok : note.isGood == false ? Theme.danger : Color.secondary)
        .accessibilityIdentifier("form.server.note")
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
            Button(backTitle, action: back).linkButtonStyle().disabled(busy).accessibilityIdentifier("form.back")
                .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

#if os(macOS)
/// One pre-vault form step on the Mac (macOS HIG: text fields, forms): a title, a columns `Form` of
/// labelled bordered fields (the own-server option last), helper text in secondary caption, errors, one
/// prominent default button and a plain way back. The first field takes focus; Return submits.
private struct MacFormPage<Fields: View, Notes: View>: View {
    @Bindable var model: OnboardingModel
    let title: String
    var warning: String?
    var showsServer = true
    let actionTitle: String
    let actionIdentifier: String
    let submit: () -> Void
    let backTitle: String
    let back: () -> Void
    @ViewBuilder let fields: Fields
    @ViewBuilder let notes: Notes

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space4) {
            Text(title).font(.title3.weight(.semibold)).frame(maxWidth: .infinity)
            if let warning { Banner(kind: .warning, text: warning) }
            Form {
                fields
                if showsServer { ServerField(model: model) }
            }
            .formStyle(.columns)
            VStack(alignment: .leading, spacing: Theme.space1) { notes }
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let problem = model.problem { Banner(kind: .error, text: problem.message).accessibilityIdentifier("form.problem") }
            if let error = model.errorMessage { Banner(kind: .error, text: error).accessibilityIdentifier("form.error") }
            VStack(spacing: Theme.space3) {
                Button(actionTitle, action: submit)
                    .primaryAction()
                    .disabled(model.isBusy)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier(actionIdentifier)
                Button(backTitle, action: back).linkButtonStyle().disabled(model.isBusy).accessibilityIdentifier("form.back")
            }
            .padding(.top, Theme.space2)
        }
    }
}
#endif

#if os(macOS)
/// A vault on this Mac only (ADR 0027 §6, §7): what it means is said before anything is created. A
/// master password, no email, no server.
struct CreateDeviceOnlyForm: View {
    @Bindable var model: OnboardingModel
    @FocusState private var focused: Bool

    var body: some View {
        MacFormPage(
            model: model, title: "Keep your vault on this Mac only",
            warning: "This Mac will have the only copy: no server, no sync. If the Mac is lost, erased or breaks, your vault is gone unless you saved an encrypted copy somewhere else.",
            showsServer: false,
            actionTitle: model.isBusy ? "Creating your keys…" : "Create my vault", actionIdentifier: "deviceOnly.submit",
            submit: { Task { await model.createDeviceOnly() } }, backTitle: "Back", back: { model.go(to: .welcome) }
        ) {
            SecureField("Master password", text: $model.password, prompt: Text("At least 10 characters"))
                .textFieldStyle(.roundedBorder).focused($focused).accessibilityIdentifier("deviceOnly.password")
            SecureField("Repeat password", text: $model.confirmPassword, prompt: Text("Same password"))
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("deviceOnly.confirm")
        } notes: {
            Text("No email or account needed. We can't reset your master password: your Recovery Key can.")
        }
        .onAppear { focused = true }
    }
}
#endif

struct CreateAccountForm: View {
    @Bindable var model: OnboardingModel
    #if os(macOS)
    @FocusState private var emailFocused: Bool
    #endif

    var body: some View {
        #if os(macOS)
        MacFormPage(
            model: model, title: model.usesSetupCode ? "Set up your account" : "Create your account",
            actionTitle: model.isBusy ? "Creating your keys…" : "Create account", actionIdentifier: "create.submit",
            submit: { Task { await model.create() } }, backTitle: "Back", back: { model.go(to: .welcome) }
        ) {
            TextField("Email", text: $model.email, prompt: Text(verbatim: "name@example.com"))
                .textFieldStyle(.roundedBorder).plainTextEntry(email: true)
                .focused($emailFocused).accessibilityIdentifier("create.email")
            if model.usesSetupCode {
                SecureField("Setup code", text: $model.setupCode, prompt: Text(verbatim: "ABCDE-FGHIJ-KLMNO-PQRST-UVWXY-Z"))
                    .textFieldStyle(.roundedBorder).accessibilityIdentifier("create.setupCode")
            }
            SecureField("Master password", text: $model.password, prompt: Text("At least 10 characters"))
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("create.password")
            SecureField("Repeat password", text: $model.confirmPassword, prompt: Text("Same password"))
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("create.confirm")
            TextField("Device name", text: $model.deviceName)
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("create.device")
        } notes: {
            Text(Self.notes(model.usesSetupCode))
        }
        .onAppear { emailFocused = true }
        #else
        Section {
            FieldRow(label: "Email") {
                TextField("name@example.com", text: $model.email)
                    .plainTextEntry(email: true).accessibilityIdentifier("create.email")
            }
            if model.usesSetupCode {
                FieldRow(label: "Setup code") {
                    SecureField("ABCDE-FGHIJ-…", text: $model.setupCode)
                        .secretEntry().accessibilityIdentifier("create.setupCode")
                }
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
            Text(model.usesSetupCode ? "Set up your account" : "Create your account")
        } footer: {
            Text(Self.notes(model.usesSetupCode))
        }
        ServerField(model: model)
        FormErrors(problem: model.problem, error: model.errorMessage)
        FormActions(
            title: model.isBusy ? "Creating your keys…" : "Create account", busy: model.isBusy,
            identifier: "create.submit", submit: { Task { await model.create() } },
            backTitle: "Back", back: { model.go(to: .welcome) })
        #endif
    }
}

extension CreateAccountForm {
    static func notes(_ usesSetupCode: Bool) -> String {
        usesSetupCode
            ? "Use the setup code your server's administrator gave you. If it was made for one email, use that email. We can't reset your master password: your Recovery Key can."
            : "Your email is used only to sign in. We can't reset your master password: your Recovery Key can."
    }
}

struct SignInForm: View {
    @Bindable var model: OnboardingModel
    #if os(macOS)
    @FocusState private var emailFocused: Bool
    #endif

    var body: some View {
        #if os(macOS)
        MacFormPage(
            model: model, title: "Sign in on this \(DeviceWord.name)",
            actionTitle: model.isBusy ? "Signing in…" : "Sign in", actionIdentifier: "signin.submit",
            submit: { Task { await model.signIn() } }, backTitle: "Back", back: { model.go(to: .welcome) }
        ) {
            TextField("Email", text: $model.email, prompt: Text(verbatim: "name@example.com"))
                .textFieldStyle(.roundedBorder).plainTextEntry(email: true)
                .focused($emailFocused).accessibilityIdentifier("signin.email")
            SecureField("Secret Key", text: $model.secretKeyText, prompt: Text("UK1-…"))
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("signin.secretKey")
            SecureField("Master password", text: $model.password)
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("signin.password")
            TextField("Device name", text: $model.deviceName)
                .textFieldStyle(.roundedBorder).accessibilityIdentifier("signin.device")
        } notes: {
            Text("You need the email, Secret Key and master password from your Emergency Kit.")
            if !model.secretKeyText.isEmpty {
                Label(
                    model.secretKeyLooksValid ? "Secret Key looks right" : "Keep typing: the check character isn't valid yet",
                    systemImage: model.secretKeyLooksValid ? "checkmark.circle.fill" : "ellipsis.circle")
                    .foregroundStyle(model.secretKeyLooksValid ? Theme.ok : Color.secondary)
            }
        }
        .onAppear { emailFocused = true }
        #else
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
        ServerField(model: model)
        FormErrors(problem: model.problem, error: model.errorMessage)
        FormActions(
            title: model.isBusy ? "Signing in…" : "Sign in", busy: model.isBusy,
            identifier: "signin.submit", submit: { Task { await model.signIn() } },
            backTitle: "Back", back: { model.go(to: .welcome) })
        #endif
    }
}

struct RecoveryForm: View {
    @Bindable var model: OnboardingModel
    #if os(macOS)
    @FocusState private var firstFocused: Bool
    #endif

    var body: some View {
        #if os(macOS)
        if model.step == .recoverKey {
            MacFormPage(
                model: model, title: "Recover your account",
                actionTitle: model.isBusy ? "Checking…" : "Continue", actionIdentifier: "recover.continue",
                submit: { Task { await model.beginRecovery() } }, backTitle: "Back", back: { model.go(to: .welcome) }
            ) {
                TextField("Email", text: $model.email, prompt: Text(verbatim: "name@example.com"))
                    .textFieldStyle(.roundedBorder).plainTextEntry(email: true)
                    .focused($firstFocused).accessibilityIdentifier("recover.email")
                SecureField("Recovery Key", text: $model.recoveryKeyText, prompt: Text("UKR1-…"))
                    .textFieldStyle(.roundedBorder).accessibilityIdentifier("recover.key")
            } notes: {
                Text("Enter your email and the Recovery Key from your Emergency Kit.")
            }
            .onAppear { firstFocused = true }
        } else {
            MacFormPage(
                model: model, title: "Choose a new master password",
                warning: "This signs out all your other devices and replaces your Secret Key and Recovery Key.",
                showsServer: false,
                actionTitle: model.isBusy ? "Creating new keys…" : "Replace my keys", actionIdentifier: "recover.finish",
                submit: { Task { await model.finishRecovery() } },
                backTitle: "Cancel recovery", back: { Task { await model.cancelRecovery() } }
            ) {
                SecureField("New password", text: $model.newPassword, prompt: Text("At least 10 characters"))
                    .textFieldStyle(.roundedBorder)
                    .focused($firstFocused).accessibilityIdentifier("recover.newPassword")
                SecureField("Repeat password", text: $model.confirmNewPassword, prompt: Text("Same password"))
                    .textFieldStyle(.roundedBorder).accessibilityIdentifier("recover.confirmNewPassword")
            } notes: {
                EmptyView()
            }
            .onAppear { firstFocused = true }
        }
        #else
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
            ServerField(model: model)
            FormErrors(problem: model.problem, error: model.errorMessage)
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
            FormErrors(problem: model.problem, error: model.errorMessage)
            FormActions(
                title: model.isBusy ? "Creating new keys…" : "Replace my keys", busy: model.isBusy,
                identifier: "recover.finish", submit: { Task { await model.finishRecovery() } },
                backTitle: "Cancel recovery", back: { Task { await model.cancelRecovery() } })
        }
        #endif
    }
}
