import Foundation

/// What a fetch returns: a normalised PNG and the origin it came from (`https://host[:port]`).
public struct FetchedIcon: Sendable, Equatable {
    public let png: Data
    public let origin: String
    public init(png: Data, origin: String) {
        self.png = png
        self.origin = origin
    }
}

/// Why no icon could be fetched. Plain cases only: no URL, no query string, no vault data.
public enum IconFetchError: Error, Sendable, Equatable {
    case noWebsite, unreachable, noIconFound, tooLarge
}

/// Fetches a site's icon, once, while the user edits a login (ADR 0026). A protocol so models are tested with a fake.
public protocol IconFetching: Sendable {
    func fetchIcon(forWebsite website: String) async throws -> FetchedIcon
}

/// The real fetcher. It asks Google's icon service for the site's host name (owner decision 2026-12-29), and the site
/// itself when Google has no icon or does not answer. A private or local host is never named to Google. Plain GETs: an
/// ephemeral session with no cookies, credentials, cache or referrer, a generic `User-Agent: UrKey`, 5 s for each
/// request and 10 s for everything (a bad network ends the fetch, it never holds up the editor), at most 3 redirects
/// that must stay on https (http only for local test hosts) and must not reach a loopback, private or
/// link-local address unless the site itself is one, and hard body caps (256 KB page, 512 KB image).
/// SVG icons are skipped. Images go through `IconNormalizer`.
public struct IconFetcher: IconFetching {
    public static let htmlCap = 256 * 1024
    public static let imageCap = 512 * 1024
    public static let maxRedirects = 3
    static let maxCandidates = 8
    static let requestTimeout: TimeInterval = 5
    static let iconSize = 64

    private let session: URLSession
    private let totalTimeout: Duration

    /// `configuration` is for tests (a stub `URLProtocol`); the app uses the default.
    public init(configuration: URLSessionConfiguration? = nil, totalTimeout: Duration = .seconds(10)) {
        self.totalTimeout = totalTimeout
        let c = configuration ?? .ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCredentialStorage = nil
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.timeoutIntervalForRequest = Self.requestTimeout
        c.timeoutIntervalForResource = Self.requestTimeout
        c.waitsForConnectivity = false
        c.httpAdditionalHeaders = ["User-Agent": "UrKey"]
        session = URLSession(configuration: c)
    }

    // MARK: URL rules

    /// The page to read: https, or http for a local test host as typed. A site typed as `http://` is
    /// upgraded to https (never fetched in clear). A bare `example.com` is read as https.
    public static func websiteURL(from text: String) -> URL? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 2000 else { return nil }
        if !t.contains("://") { t = "https://" + t }
        guard var parts = URLComponents(string: t), let scheme = parts.scheme?.lowercased(),
            let host = parts.host, !host.isEmpty
        else { return nil }
        parts.user = nil
        parts.password = nil
        parts.fragment = nil
        switch scheme {
        case "https": break
        case "http": if !isLocalTestHost(host) { parts.scheme = "https" }
        default: return nil
        }
        return parts.url
    }

    /// Hosts that may be fetched over plain http (tests and local development only).
    static func isLocalTestHost(_ host: String) -> Bool {
        let h = host.lowercased()
        return h == "localhost" || h == "127.0.0.1" || h == "[::1]" || h == "::1" || h.hasSuffix(".test") || h.hasSuffix(".localhost")
    }

    /// Loopback, private, link-local and unspecified addresses, and local-only names.
    static func isPrivateHost(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || h.hasSuffix(".localhost") || h.hasSuffix(".local") || h.hasSuffix(".internal") || h.hasSuffix(".test") {
            return true
        }
        let v4 = h.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        if v4.count == 4, h.split(separator: ".").count == 4 {
            switch (v4[0], v4[1]) {
            case (0, _), (10, _), (127, _), (169, 254), (192, 168): return true
            case (172, 16...31): return true
            case (100, 64...127): return true
            default: return false
            }
        }
        if h.contains(":") {
            if h == "::1" || h == "::" || h.hasPrefix("fe8") || h.hasPrefix("fe9") || h.hasPrefix("fea") || h.hasPrefix("feb") { return true }
            if h.hasPrefix("fc") || h.hasPrefix("fd") { return true }
            if h.hasPrefix("::ffff:") { return true }
        }
        return false
    }

    /// Whether a (redirect or candidate) URL may be requested, given the host the user started from.
    static func isAllowed(_ url: URL, originalHost: String) -> Bool {
        guard let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty else { return false }
        if url.user != nil || url.password != nil { return false }
        let originalPrivate = isPrivateHost(originalHost)
        if isPrivateHost(host) && !originalPrivate { return false }
        switch scheme {
        case "https": return true
        case "http": return isLocalTestHost(host) && originalPrivate
        default: return false
        }
    }

    static func origin(of url: URL) -> String {
        var s = "\(url.scheme ?? "https")://\(url.host ?? "")"
        if let port = url.port { s += ":\(port)" }
        return s
    }

    /// Google's address for the icon of `host`: the host name only, never the path, the port or anything else typed.
    /// Nil for a host that is private, local, a single word or an IP address.
    static func serviceURL(forHost host: String) -> URL? {
        let h = host.lowercased()
        guard h.contains("."), !h.contains(":"), !isPrivateHost(h), h.split(separator: ".").last?.contains(where: \.isLetter) == true
        else { return nil }
        var parts = URLComponents(string: "https://www.google.com/s2/favicons")
        parts?.queryItems = [URLQueryItem(name: "domain", value: h), URLQueryItem(name: "sz", value: String(iconSize))]
        return parts?.url
    }

    // MARK: fetching

    public func fetchIcon(forWebsite website: String) async throws -> FetchedIcon {
        guard let page = Self.websiteURL(from: website), let host = page.host else { throw IconFetchError.noWebsite }
        return try await withThrowingTaskGroup(of: FetchedIcon.self) { group in
            group.addTask {
                if let icon = await iconFromService(host: host, page: page) { return icon }
                return try await iconFromSite(page, originalHost: host)
            }
            group.addTask { [totalTimeout] in
                try await Task.sleep(for: totalTimeout)
                throw IconFetchError.unreachable
            }
            defer { group.cancelAll() }
            guard let icon = try await group.next() else { throw IconFetchError.unreachable }
            return icon
        }
    }

    /// Nil when Google has no icon (it answers 404), cannot be reached or is too slow.
    private func iconFromService(host: String, page: URL) async -> FetchedIcon? {
        guard let url = Self.serviceURL(forHost: host), let serviceHost = url.host,
            let (data, _) = try? await get(url, cap: Self.imageCap, originalHost: serviceHost),
            let png = IconNormalizer.normalize(data)
        else { return nil }
        return FetchedIcon(png: png, origin: Self.origin(of: page))
    }

    private func iconFromSite(_ page: URL, originalHost: String) async throws -> FetchedIcon {
        var sawResponse = false
        var sawTooLarge = false
        var sawOther = false

        func record(_ error: any Error) {
            if let e = error as? Failure, e == .tooLarge { sawTooLarge = true } else if error is Failure { sawResponse = true } else { sawOther = true }
        }

        var finalPage = page
        var candidates: [URL] = []
        do {
            let (data, response) = try await get(page, cap: Self.htmlCap, originalHost: originalHost)
            sawResponse = true
            finalPage = response.url ?? page
            candidates = IconLinks.candidates(inHTML: data, base: finalPage)
        } catch { record(error) }

        if let favicon = URL(string: "/favicon.ico", relativeTo: finalPage)?.absoluteURL { candidates.append(favicon) }
        var seen = Set<String>()
        candidates = candidates.filter { seen.insert($0.absoluteString).inserted }.prefix(Self.maxCandidates).map { $0 }

        for candidate in candidates {
            try Task.checkCancellation()
            if candidate.scheme == "data" {
                if let data = IconLinks.dataURLPayload(candidate), data.count <= Self.imageCap, let png = IconNormalizer.normalize(data) {
                    return FetchedIcon(png: png, origin: Self.origin(of: finalPage))
                }
                continue
            }
            guard Self.isAllowed(candidate, originalHost: originalHost) else { continue }
            do {
                let (data, response) = try await get(candidate, cap: Self.imageCap, originalHost: originalHost)
                sawResponse = true
                if let png = IconNormalizer.normalize(data) {
                    return FetchedIcon(png: png, origin: Self.origin(of: response.url ?? candidate))
                }
            } catch { record(error) }
        }
        if sawTooLarge { throw IconFetchError.tooLarge }
        if !sawResponse && sawOther { throw IconFetchError.unreachable }
        throw IconFetchError.noIconFound
    }

    private enum Failure: Error, Equatable { case badStatus, tooLarge, blockedRedirect }

    /// One plain GET with the body capped. Any non-2xx answer is a `Failure.badStatus`.
    private func get(_ url: URL, cap: Int, originalHost: String) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue(nil, forHTTPHeaderField: "Referer")
        request.setValue("image/*,text/html;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")
        let guardDelegate = RedirectGuard(originalHost: originalHost)
        let (bytes, response) = try await session.bytes(for: request, delegate: guardDelegate)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else { throw guardDelegate.blocked ? Failure.blockedRedirect : Failure.badStatus }
        if http.expectedContentLength > Int64(cap) { throw Failure.tooLarge }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > cap { throw Failure.tooLarge }
        }
        return (data, http)
    }
}

/// Applies the redirect rules to one request: at most 3, each target allowed by `isAllowed`, and no
/// Referer carried over.
private final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let originalHost: String
    private let lock = NSLock()
    private var count = 0
    private var wasBlocked = false
    var blocked: Bool { lock.withLock { wasBlocked } }

    init(originalHost: String) { self.originalHost = originalHost }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        let allowed: Bool = lock.withLock {
            count += 1
            guard count <= IconFetcher.maxRedirects, let url = request.url, IconFetcher.isAllowed(url, originalHost: originalHost) else {
                wasBlocked = true
                return false
            }
            return true
        }
        guard allowed else { return completionHandler(nil) }
        var next = request
        next.setValue(nil, forHTTPHeaderField: "Referer")
        next.setValue(nil, forHTTPHeaderField: "Authorization")
        next.httpShouldHandleCookies = false
        completionHandler(next)
    }
}

/// Finds icon links in an HTML page. Tolerant: malformed markup yields what could be read.
enum IconLinks {
    struct Link: Equatable {
        var href: String
        var apple: Bool
        var size: Int
    }

    /// Icon URLs from the page, best first, resolved against `base`. SVG icons are left out.
    static func candidates(inHTML data: Data, base: URL) -> [URL] {
        let html = String(decoding: data.prefix(IconFetcher.htmlCap), as: UTF8.self)
        let links = parse(html)
        let ranked = links.enumerated().sorted { a, b in
            let sa = score(a.element), sb = score(b.element)
            return sa != sb ? sa > sb : a.offset < b.offset
        }
        return ranked.compactMap { resolve($0.element.href, base: base) }
    }

    static func score(_ link: Link) -> Int {
        let effective = (1...512).contains(link.size) ? link.size : 0
        return (link.apple ? 1000 : 0) + effective
    }

    private static func resolve(_ href: String, base: URL) -> URL? {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("data:") { return URL(string: trimmed) }
        guard !trimmed.isEmpty, let url = URL(string: trimmed, relativeTo: base)?.absoluteURL else { return nil }
        return url
    }

    /// The decoded bytes of a base64 `data:image/...` URL, nil for anything else (including SVG).
    static func dataURLPayload(_ url: URL) -> Data? {
        let s = url.absoluteString
        guard let comma = s.firstIndex(of: ","), s.lowercased().hasPrefix("data:image/") else { return nil }
        let meta = s[s.startIndex..<comma].lowercased()
        guard meta.hasSuffix(";base64"), !meta.contains("svg") else { return nil }
        let payload = String(s[s.index(after: comma)...]).removingPercentEncoding ?? ""
        guard payload.count <= IconFetcher.imageCap * 2 else { return nil }
        return Data(base64Encoded: payload)
    }

    /// Reads every `<link ...>` tag whose `rel` names an icon.
    static func parse(_ html: String) -> [Link] {
        var out: [Link] = []
        var search = html.startIndex
        while let start = html.range(of: "<link", options: .caseInsensitive, range: search..<html.endIndex) {
            let after = start.upperBound
            // `<link` must end the tag name (not `<linkfoo`).
            guard after < html.endIndex, html[after].isWhitespace || html[after] == "/" else {
                search = after
                continue
            }
            var i = after
            var quote: Character?
            while i < html.endIndex {
                let c = html[i]
                if let q = quote { if c == q { quote = nil } } else if c == "\"" || c == "'" { quote = c } else if c == ">" { break }
                i = html.index(after: i)
            }
            let tag = String(html[after..<i])
            search = i < html.endIndex ? html.index(after: i) : html.endIndex
            let attrs = attributes(tag)
            guard let rel = attrs["rel"]?.lowercased(), let href = attrs["href"], !href.isEmpty else { continue }
            let tokens = rel.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            let apple = tokens.contains { $0.hasPrefix("apple-touch-icon") }
            guard apple || tokens.contains("icon") else { continue }
            let type = attrs["type"]?.lowercased() ?? ""
            let path = href.lowercased().split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? ""
            if type.contains("svg") || path.hasSuffix(".svg") || href.lowercased().hasPrefix("data:image/svg") { continue }
            out.append(Link(href: href, apple: apple, size: largestSize(attrs["sizes"])))
        }
        return out
    }

    /// `sizes="16x16 32x32"` gives 32; `any` or nothing gives 0.
    static func largestSize(_ sizes: String?) -> Int {
        guard let sizes else { return 0 }
        return sizes.lowercased().split(whereSeparator: { $0.isWhitespace }).compactMap { part -> Int? in
            let dims = part.split(separator: "x")
            guard dims.count == 2, let w = Int(dims[0]), let h = Int(dims[1]) else { return nil }
            return max(w, h)
        }.max() ?? 0
    }

    /// Attribute names (lower case) to values, for quoted, single-quoted and bare values.
    static func attributes(_ tag: String) -> [String: String] {
        var out: [String: String] = [:]
        let chars = Array(tag)
        var i = 0
        while i < chars.count {
            while i < chars.count, chars[i].isWhitespace || chars[i] == "/" { i += 1 }
            let nameStart = i
            while i < chars.count, !chars[i].isWhitespace, chars[i] != "=", chars[i] != "/" { i += 1 }
            let name = String(chars[nameStart..<i]).lowercased()
            while i < chars.count, chars[i].isWhitespace { i += 1 }
            var value = ""
            if i < chars.count, chars[i] == "=" {
                i += 1
                while i < chars.count, chars[i].isWhitespace { i += 1 }
                if i < chars.count, chars[i] == "\"" || chars[i] == "'" {
                    let q = chars[i]
                    i += 1
                    let s = i
                    while i < chars.count, chars[i] != q { i += 1 }
                    value = String(chars[s..<i])
                    if i < chars.count { i += 1 }
                } else {
                    let s = i
                    while i < chars.count, !chars[i].isWhitespace { i += 1 }
                    value = String(chars[s..<i])
                }
            }
            if !name.isEmpty, out[name] == nil { out[name] = value.replacingOccurrences(of: "&amp;", with: "&") }
        }
        return out
    }
}
