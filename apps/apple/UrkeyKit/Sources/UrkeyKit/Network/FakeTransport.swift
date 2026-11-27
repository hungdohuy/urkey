import Foundation

/// A scripted transport for tests and UI-test mode: it records every request and answers from a
/// queue of replies or from a handler. Nothing touches the network.
public final class FakeTransport: HTTPTransport, @unchecked Sendable {
    public enum Reply: Sendable {
        case response(status: Int, body: Data)
        case failure(URLError.Code)
    }

    private let lock = NSLock()
    private var queue: [Reply] = []
    private var log: [URLRequest] = []
    private let handler: (@Sendable (URLRequest) -> Reply)?

    /// Answers from `handler` when given, otherwise from the queue (`enqueue`).
    public init(handler: (@Sendable (URLRequest) -> Reply)? = nil) {
        self.handler = handler
    }

    public func enqueue(status: Int, json: String = "{}") {
        lock.withLock { queue.append(.response(status: status, body: Data(json.utf8))) }
    }

    public func enqueueFailure(_ code: URLError.Code = .notConnectedToInternet) {
        lock.withLock { queue.append(.failure(code)) }
    }

    /// Every request received so far, oldest first.
    public var requests: [URLRequest] { lock.withLock { log } }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let reply: Reply = lock.withLock {
            log.append(request)
            if let handler { return handler(request) }
            return queue.isEmpty ? .failure(.cannotConnectToHost) : queue.removeFirst()
        }
        switch reply {
        case .failure(let code):
            throw URLError(code)
        case .response(let status, let body):
            let response = HTTPURLResponse(
                url: request.url ?? URL(string: "http://fake.invalid")!, statusCode: status,
                httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
            return (body, response)
        }
    }
}

extension URLRequest {
    /// The request body as text (tests).
    public var bodyText: String { httpBody.map { String(decoding: $0, as: UTF8.self) } ?? "" }
}
