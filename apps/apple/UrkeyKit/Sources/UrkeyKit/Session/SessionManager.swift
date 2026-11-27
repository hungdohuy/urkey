import Foundation
import UrkeyCore

/// Something the user must be told about, found while talking to the server.
public enum SessionEvent: Sendable, Equatable {
    /// `401 device_revoked`: this device was removed from the account (sync.md §8.3).
    case revoked
    /// The server does not know this device (review N-2): sign in again, keeping local data.
    case unknownDevice
    /// `426 update_required`: stop syncing, keep working offline.
    case updateRequired
}

/// Holds the bearer token (in memory only) and keeps it fresh with the device key
/// (crypto §7.9, design §4.4).
///
/// - A session is refreshed when there is none or it expires within 60 s: challenge, sign
///   `refresh_message` with the device key, `POST /v1/auth/refresh`. Concurrent callers share one
///   refresh.
/// - A `401 unauthorized` on a call drops the token, refreshes and retries once.
/// - Locking calls `drop()`: the token is forgotten without a server call, so a locked app holds
///   no credential except the Keychain items. A refresh that finishes after a lock is discarded.
public actor SessionManager {
    private let api: APIClient
    private let accountId: String
    private let deviceId: String
    private let signer: DeviceSigner
    private let now: @Sendable () -> Date
    private let continuation: AsyncStream<SessionEvent>.Continuation

    /// Events for the UI (single consumer).
    public nonisolated let events: AsyncStream<SessionEvent>

    private var token: String?
    private var expiresAt: Date?
    private var refreshing: Task<String, any Error>?
    private var epoch: UInt64 = 0

    public init(
        api: APIClient, accountId: String, deviceId: String, signer: DeviceSigner,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.api = api
        self.accountId = accountId
        self.deviceId = deviceId
        self.signer = signer
        self.now = now
        (events, continuation) = AsyncStream.makeStream()
    }

    /// Whether a usable session exists right now (tests and status display).
    public var hasSession: Bool { validToken() != nil }

    /// Returns a token with at least 60 s left, refreshing if needed.
    @discardableResult
    public func ensureSession() async throws -> String {
        if let token = validToken() { return token }
        if let refreshing { return try await refreshing.value }
        let task = Task { try await self.refresh() }
        refreshing = task
        do {
            let token = try await task.value
            refreshing = nil
            return token
        } catch {
            refreshing = nil
            throw error
        }
    }

    /// One authorized call. A `401 unauthorized` triggers one refresh and one retry.
    public func send(_ method: String, _ path: String, body: Data? = nil) async throws -> Data {
        let used = try await ensureSession()
        do {
            return try await api.send(method, path, body: body, token: used)
        } catch let error as APIError where error.status == 401 && error.code != "device_revoked" {
            if token == used { clearToken() }
            let fresh = try await ensureSession()
            do {
                return try await api.send(method, path, body: body, token: fresh)
            } catch let again as APIError {
                throw report(again)
            }
        } catch let error as APIError {
            throw report(error)
        }
    }

    /// Forgets the token (lock). No server call.
    public func drop() {
        epoch &+= 1
        clearToken()
        refreshing?.cancel()
        refreshing = nil
    }

    /// Uses a session the server just issued (account creation, sign-in, recovery) instead of
    /// refreshing for one.
    public func adopt(_ session: SessionResponse) {
        token = session.sessionToken
        expiresAt = Date(timeIntervalSince1970: Double(session.expiresAt) / 1000)
    }

    /// Ends the session on the server (best effort), then forgets it (sign-out).
    public func logout() async {
        if let token { try? await api.logout(token: token) }
        drop()
    }

    // MARK: helpers

    private func validToken() -> String? {
        guard let token, let expiresAt, expiresAt.timeIntervalSince(now()) >= 60 else { return nil }
        return token
    }

    private func clearToken() {
        token = nil
        expiresAt = nil
    }

    private func refresh() async throws -> String {
        let startedAt = epoch
        do {
            let challenge = try await api.challenge(accountId: accountId, purpose: "refresh")
            let message: Data
            do {
                message = try refreshMessage(accountId: accountId, nonce: challenge.nonce, deviceId: deviceId)
            } catch let error as CoreError {
                throw UrkeyError(error)
            }
            let signature = try signer.sign(message)
            let session = try await api.refresh(
                accountId: accountId, deviceId: deviceId, challengeId: challenge.challengeId,
                signature: signature)
            // Locked while we waited: the new session must not outlive the lock.
            guard epoch == startedAt else { throw UrkeyError.locked }
            token = session.sessionToken
            expiresAt = Date(timeIntervalSince1970: Double(session.expiresAt) / 1000)
            return session.sessionToken
        } catch let error as APIError {
            // The server not knowing this device is a plain 401 on refresh.
            if error.status == 401 && error.code != "device_revoked" {
                continuation.yield(.unknownDevice)
                throw UrkeyError.unknownDevice
            }
            throw report(error)
        } catch UrkeyError.revoked {
            // No device key left: the same state as a revoked device.
            continuation.yield(.revoked)
            throw UrkeyError.revoked
        }
    }

    /// Maps an HTTP failure to the UI error and raises the matching event.
    private func report(_ error: APIError) -> UrkeyError {
        let mapped = UrkeyError(error)
        switch mapped {
        case .revoked: continuation.yield(.revoked)
        case .updateRequired: continuation.yield(.updateRequired)
        default: break
        }
        return mapped
    }
}
