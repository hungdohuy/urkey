import SwiftUI
import UrkeyAppModel
import UrkeyKit

/// Welcome, create account, sign in and recovery (screens.md §3.1 to §3.5), one column.
struct WelcomeView: View {
    @Bindable var model: OnboardingModel

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.space6) {
                VStack(spacing: Theme.space2) {
                    Text("urkey")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.accent)
                        .accessibilityIdentifier("welcome.title")
                    Text("A password manager that keeps everything on your devices, encrypted.")
                        .font(.callout).foregroundStyle(Theme.text2).multilineTextAlignment(.center)
                }
                switch model.step {
                case .welcome: choices
                case .create: CreateAccountForm(model: model)
                case .signIn: SignInForm(model: model)
                case .recoverKey, .recoverNewPassword: RecoveryForm(model: model)
                }
            }
            .padding(Theme.space8)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
        }
    }

    private var choices: some View {
        VStack(spacing: Theme.space3) {
            Button("Create an account") { model.go(to: .create) }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("welcome.create")
            Button("Sign in on this Mac") { model.go(to: .signIn) }
                .accessibilityIdentifier("welcome.signIn")
            Button("I lost my master password") { model.go(to: .recoverKey) }
                .buttonStyle(.link)
                .accessibilityIdentifier("welcome.recover")
        }
    }
}

/// Shared pieces of the forms.
private struct FormErrors: View {
    let problem: FormProblem?
    let error: UrkeyError?

    var body: some View {
        if let problem { Banner(kind: .error, text: problem.message).accessibilityIdentifier("form.problem") }
        if let error { Banner(kind: .error, text: error.message).accessibilityIdentifier("form.error") }
    }
}

private struct AdvancedServer: View {
    @Bindable var model: OnboardingModel

    var body: some View {
        DisclosureGroup("Advanced") {
            TextField("Server (leave empty for the default)", text: $model.server)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .accessibilityIdentifier("form.server")
        }
        .font(.callout)
    }
}

struct CreateAccountForm: View {
    @Bindable var model: OnboardingModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text("Create your account").font(.title3.weight(.semibold))
            Text("Your email is used only to sign in. We can't reset your master password: your Recovery Key can.")
                .font(.callout).foregroundStyle(Theme.text2)
            TextField("Email", text: $model.email)
                .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                .accessibilityIdentifier("create.email")
            SecureField("Master password (at least 10 characters)", text: $model.password)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("create.password")
            SecureField("Repeat the master password", text: $model.confirmPassword)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("create.confirm")
            TextField("Name of this Mac", text: $model.deviceName)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("create.device")
            AdvancedServer(model: model)
            FormErrors(problem: model.problem, error: model.error)
            Button(model.isBusy ? "Creating your keys…" : "Create account") { Task { await model.create() } }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(model.isBusy)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("create.submit")
            Button("Back") { model.go(to: .welcome) }.buttonStyle(.link).disabled(model.isBusy)
        }
    }
}

struct SignInForm: View {
    @Bindable var model: OnboardingModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text("Sign in on this Mac").font(.title3.weight(.semibold))
            Text("You need the email, Secret Key and master password from your Emergency Kit.")
                .font(.callout).foregroundStyle(Theme.text2)
            TextField("Email", text: $model.email)
                .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                .accessibilityIdentifier("signin.email")
            SecureField("Secret Key (UK1-…)", text: $model.secretKeyText)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("signin.secretKey")
            if !model.secretKeyText.isEmpty {
                Text(model.secretKeyLooksValid ? "Secret Key looks right" : "Keep typing: the check character isn't valid yet")
                    .font(.caption).foregroundStyle(model.secretKeyLooksValid ? Theme.ok : Theme.text3)
            }
            SecureField("Master password", text: $model.password)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("signin.password")
            TextField("Name of this Mac", text: $model.deviceName)
                .textFieldStyle(.roundedBorder)
            AdvancedServer(model: model)
            FormErrors(problem: model.problem, error: model.error)
            Button(model.isBusy ? "Signing in…" : "Sign in") { Task { await model.signIn() } }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(model.isBusy)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("signin.submit")
            Button("Back") { model.go(to: .welcome) }.buttonStyle(.link).disabled(model.isBusy)
        }
    }
}

struct RecoveryForm: View {
    @Bindable var model: OnboardingModel

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            if model.step == .recoverKey {
                Text("Recover your account").font(.title3.weight(.semibold))
                Text("Enter your email and the Recovery Key from your Emergency Kit.")
                    .font(.callout).foregroundStyle(Theme.text2)
                TextField("Email", text: $model.email)
                    .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                    .accessibilityIdentifier("recover.email")
                SecureField("Recovery Key (UKR1-…)", text: $model.recoveryKeyText)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("recover.key")
                AdvancedServer(model: model)
                FormErrors(problem: model.problem, error: model.error)
                Button(model.isBusy ? "Checking…" : "Continue") { Task { await model.beginRecovery() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(model.isBusy)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("recover.continue")
                Button("Back") { model.go(to: .welcome) }.buttonStyle(.link).disabled(model.isBusy)
            } else {
                Text("Choose a new master password").font(.title3.weight(.semibold))
                Banner(kind: .warning, text: "This signs out all your other devices and replaces your Secret Key and Recovery Key.")
                SecureField("New master password (at least 10 characters)", text: $model.newPassword)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("recover.newPassword")
                SecureField("Repeat the new master password", text: $model.confirmNewPassword)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("recover.confirmNewPassword")
                FormErrors(problem: model.problem, error: model.error)
                Button(model.isBusy ? "Creating new keys…" : "Replace my keys") { Task { await model.finishRecovery() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(model.isBusy)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("recover.finish")
                Button("Cancel recovery") { Task { await model.cancelRecovery() } }.buttonStyle(.link).disabled(model.isBusy)
            }
        }
    }
}
