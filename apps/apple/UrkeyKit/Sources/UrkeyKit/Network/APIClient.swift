import Foundation

/// A failed HTTP exchange: the status (0 for a network failure) and the server's machine-readable
/// code (`unauthorized`, `device_revoked`, `rate_limited`, …). Never a body or any value.
public struct APIError: Error, Equatable, Sendable {
    public var status: Int
    public var code: String

    public init(status: Int, code: String) {
        self.status = status
        self.code = code
    }
}

/// A single-use challenge to sign (`POST /v1/auth/challenge`).
public struct Challenge: Decodable, Sendable, Equatable {
    public var challengeId: String
    /// Base64url, 32 bytes.
    public var nonce: String
    public var expiresAt: Int64
}

/// A bearer session (`POST /v1/auth/refresh`, login). `expiresAt` is Unix milliseconds.
public struct SessionResponse: Decodable, Sendable, Equatable {
    public var sessionToken: String
    public var expiresAt: Int64
    public var scope: String
}

/// Builds requests for the API in `docs/architecture/api.md` and maps failures to `APIError`.
/// Bodies are JSON bytes; typed endpoints for the auth flow are here, the sync and account
/// endpoints are added by the flows that use them.
public struct APIClient: Sendable {
    /// The default `Urkey-Client` platform; the server accepts `[a-z0-9-]{1,32}`. Another client
    /// (iOS, or a future Linux or Windows one) passes its own.
    public static let platform = "macos-app"

    let transport: any HTTPTransport
    let origin: String
    let clientVersion: String
    let platform: String

    public init(
        transport: any HTTPTransport, origin: String, clientVersion: String, platform: String = APIClient.platform
    ) {
        self.transport = transport
        self.origin = origin.hasSuffix("/") ? String(origin.dropLast()) : origin
        self.clientVersion = clientVersion
        self.platform = platform
    }

    /// `https` for any host; plain `http` only to this machine (the CLI has the same rule).
    static func allows(scheme: String, host: String) -> Bool {
        scheme == "https" || ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host.lowercased())
    }

    /// Sends one request and returns the body of a 2xx response.
    public func send(_ method: String, _ path: String, body: Data? = nil, token: String? = nil) async throws -> Data {
        // `URL(string:)` accepts almost anything (it percent-encodes spaces), so check the origin.
        guard let parts = URLComponents(string: origin),
            let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = parts.host, !host.isEmpty, Self.allows(scheme: scheme, host: host), let url = URL(string: origin + path)
        else { throw APIError(status: 0, code: "bad_origin") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("\(platform)/\(clientVersion)", forHTTPHeaderField: "Urkey-Client")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }

        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // A transport error can name the URL or a reason; the caller only needs "network".
            throw APIError(status: 0, code: "network")
        }
        guard (200..<300).contains(response.statusCode) else {
            struct Body: Decodable { var error: String }
            let code = (try? JSONDecoder().decode(Body.self, from: data))?.error ?? "unknown"
            throw APIError(status: response.statusCode, code: code)
        }
        return data
    }

    // MARK: auth

    public func challenge(accountId: String, purpose: String) async throws -> Challenge {
        struct Request: Encodable {
            var accountId: String
            var purpose: String
            enum CodingKeys: String, CodingKey {
                case accountId = "account_id"
                case purpose
            }
        }
        let body = try JSONEncoder().encode(Request(accountId: accountId, purpose: purpose))
        return try decode(Challenge.self, from: try await send("POST", "/v1/auth/challenge", body: body))
    }

    public func refresh(accountId: String, deviceId: String, challengeId: String, signature: Data) async throws
        -> SessionResponse
    {
        struct Request: Encodable {
            var accountId: String
            var deviceId: String
            var challengeId: String
            var sigDevice: String
            enum CodingKeys: String, CodingKey {
                case accountId = "account_id"
                case deviceId = "device_id"
                case challengeId = "challenge_id"
                case sigDevice = "sig_device"
            }
        }
        let body = try JSONEncoder().encode(
            Request(
                accountId: accountId, deviceId: deviceId, challengeId: challengeId,
                sigDevice: B64URL.encode(signature)))
        return try decode(SessionResponse.self, from: try await send("POST", "/v1/auth/refresh", body: body))
    }

    public func logout(token: String) async throws {
        _ = try await send("POST", "/v1/auth/logout", token: token)
    }

    func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw APIError(status: 0, code: "bad_response")
        }
    }
}
