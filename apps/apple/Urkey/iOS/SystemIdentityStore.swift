#if os(iOS)
import AuthenticationServices
import UrkeyKit

/// The live Quick fill store (ios-app.md §6.7): `ASCredentialIdentityStore`, written only by the
/// unlocked app, never by the extension. Each entry is a domain, a username and the item id as the
/// record identifier; there is no field for a password or one-time code secret.
struct SystemIdentityStore: CredentialIdentityStoring {
    func state() async -> IdentityStoreState {
        let state = await ASCredentialIdentityStore.shared.state()
        return state.isEnabled ? .enabled : .disabled
    }

    func replaceAll(_ identities: [PlannedIdentity]) async throws {
        let mapped = identities.map {
            ASPasswordCredentialIdentity(
                serviceIdentifier: ASCredentialServiceIdentifier(identifier: $0.host, type: .domain),
                user: $0.username, recordIdentifier: $0.recordIdentifier)
        }
        try await ASCredentialIdentityStore.shared.replaceCredentialIdentities(mapped)
    }

    func removeAll() async throws {
        try await ASCredentialIdentityStore.shared.removeAllCredentialIdentities()
    }
}
#endif
