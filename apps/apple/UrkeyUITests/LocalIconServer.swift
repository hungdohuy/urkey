import CoreGraphics
import Foundation
import ImageIO
import Network

/// A tiny HTTP server on 127.0.0.1 for the icon UI tests (ADR 0026): `/page` has a
/// `<link rel="icon">` to `/icon.png`; `/bare` has no link and no `/favicon.ico`. It answers plain
/// GETs only and records the paths it was asked for. Test data only; stop it when the test ends.
final class LocalIconServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "LocalIconServer")
    private let lock = NSLock()
    private var paths: [String] = []
    private var methods: [String] = []
    private(set) var port: UInt16 = 0

    /// Paths requested so far, in order.
    var requested: [String] { lock.withLock { paths } }
    var requestMethods: [String] { lock.withLock { methods } }

    /// Waits until `path` was requested `times` times since the start.
    func waitForRequest(_ path: String, times: Int = 1, timeout: TimeInterval) -> Bool {
        func done() -> Bool { requested.count { $0 == path } >= times }
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if done() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return done()
    }

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        listener = try NWListener(using: parameters)
    }

    func start() throws {
        let ready = DispatchSemaphore(value: 0)
        listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
        listener.stateUpdateHandler = { [weak self] state in
            if case .ready = state { self?.port = self?.listener.port?.rawValue ?? 0; ready.signal() }
            if case .failed = state { ready.signal() }
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, port != 0 else { throw URLError(.cannotConnectToHost) }
    }

    func stop() { listener.cancel() }

    var pageURL: String { "http://127.0.0.1:\(port)/page" }
    var bareURL: String { "http://127.0.0.1:\(port)/bare" }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            guard let self, let data, let head = String(data: data, encoding: .utf8) else { return connection.cancel() }
            let line = head.split(separator: "\r\n", maxSplits: 1).first.map(String.init) ?? ""
            let parts = line.split(separator: " ")
            let method = parts.first.map(String.init) ?? ""
            let path = parts.count > 1 ? String(parts[1]) : ""
            self.lock.withLock {
                self.paths.append(path)
                self.methods.append(method)
            }
            let (status, type, body) = self.reply(method: method, path: path)
            var response = Data("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
            response.append(body)
            connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    private func reply(method: String, path: String) -> (String, String, Data) {
        guard method == "GET" else { return ("405 Method Not Allowed", "text/plain", Data()) }
        switch path {
        case "/page":
            return ("200 OK", "text/html", Data("<html><head><link rel=\"icon\" href=\"/icon.png\" sizes=\"64x64\"></head><body>Test site</body></html>".utf8))
        case "/bare":
            return ("200 OK", "text/html", Data("<html><body>No icon here</body></html>".utf8))
        case "/icon.png":
            return ("200 OK", "image/png", Self.png)
        default:
            return ("404 Not Found", "text/plain", Data())
        }
    }

    /// A 96 px orange square (test data only).
    static let png: Data = {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(
            data: nil, width: 96, height: 96, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.95, green: 0.5, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 96, height: 96))
        let out = NSMutableData()
        let destination = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return out as Data
    }()
}
