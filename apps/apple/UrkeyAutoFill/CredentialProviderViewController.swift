import AuthenticationServices
import SwiftUI
import UIKit
import UrkeyAppModel
import UrkeyKit

/// The Password AutoFill credential provider (ADR 0022, docs/architecture/ios-app.md §6.1). It only
/// bridges the system's calls to an `AutoFillModel` and hosts `AutoFillView`; every decision is in
/// the model and the session. It never fills without the user unlocking first (R-IOS-3).
final class CredentialProviderViewController: ASCredentialProviderViewController, AutoFillCompletion {
    private let holder = AutoFillHolder()

    override func viewDidLoad() {
        super.viewDidLoad()
        let hosting = UIHostingController(rootView: AutoFillRoot(holder: holder))
        addChild(hosting)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        hosting.view.backgroundColor = .clear   // the system sheet draws the material
        view.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        hosting.didMove(toParent: self)
    }

    /// A sheet swiped away or covered: lock and cancel. A no-op once the request was completed.
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let model = holder.model { Task { await model.cancel() } }
    }

    // MARK: system calls (ios-app.md §6.1)

    override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        begin(.passwords(services: Self.services(serviceIdentifiers)))
    }

    override func prepareOneTimeCodeCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        begin(.oneTimeCodes(services: Self.services(serviceIdentifiers)))
    }

    /// There is never an unlocked state to fill from, so the system is always sent to the sheet.
    override func provideCredentialWithoutUserInteraction(for credentialRequest: any ASCredentialRequest) {
        extensionContext.cancelRequest(withError: ASExtensionError(.userInteractionRequired))
    }

    /// After a Quick fill tap: unlock, then fill the identity's item (`recordIdentifier` is the item id).
    override func prepareInterfaceToProvideCredential(for credentialRequest: any ASCredentialRequest) {
        let identity = credentialRequest.credentialIdentity
        let services = Self.services([identity.serviceIdentifier])
        if let recordId = (identity as? ASPasswordCredentialIdentity)?.recordIdentifier {
            begin(.quickFill(recordId: recordId, services: services))
        } else if identity is ASOneTimeCodeCredentialIdentity {
            // A one-time-code request is only ever answered with a code, never a password.
            if let recordId = identity.recordIdentifier {
                begin(.quickFillOneTimeCode(recordId: recordId, services: services))
            } else {
                begin(.oneTimeCodes(services: services))
            }
        } else {
            begin(.passwords(services: services))
        }
    }

    private func begin(_ request: AutoFillRequest) {
        // A new model and session for every request: nothing is kept between two of them. A request
        // that replaces a running one locks the old session first (the model's `finish`).
        if let previous = holder.model { Task { await previous.abandon() } }
        let model = AutoFillModel(request: request, session: ExtensionBootstrap.makeSession(), completion: self)
        holder.model = model   // the view starts it (`AutoFillView.task`)
    }

    /// Domains and URLs only; an app identifier is matched through the domains the system gives for it.
    private static func services(_ identifiers: [ASCredentialServiceIdentifier]) -> [AutoFillService] {
        identifiers.compactMap { identifier in
            switch identifier.type {
            case .domain: AutoFillService(kind: .domain, value: identifier.identifier)
            case .URL: AutoFillService(kind: .url, value: identifier.identifier)
            case .app: nil
            @unknown default: nil
            }
        }
    }

    // MARK: AutoFillCompletion (the session is already locked when these run)

    func fill(username: String, password: String) {
        extensionContext.completeRequest(
            withSelectedCredential: ASPasswordCredential(user: username, password: password))
    }

    func fill(oneTimeCode: String) {
        extensionContext.completeOneTimeCodeRequest(using: ASOneTimeCodeCredential(code: oneTimeCode))
    }

    func cancel() {
        extensionContext.cancelRequest(withError: ASExtensionError(.userCanceled))
    }
}

/// Holds the model of the current request so the hosted view can follow it.
@MainActor
@Observable
final class AutoFillHolder {
    var model: AutoFillModel?
}

private struct AutoFillRoot: View {
    let holder: AutoFillHolder

    var body: some View {
        Group {
            if let model = holder.model {
                AutoFillView(model: model)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(Theme.accent)
    }
}
