import CoreGraphics
import Foundation
import ImageIO
import Testing

@testable import UrkeyKit

// Item icon fetcher and normaliser (ADR 0026). No network: a stub URLProtocol answers every request.
// Test data only. Each test uses its own host names, so the shared stub table never collides.

// MARK: stub

private struct StubReply {
    var status = 200
    var headers: [String: String] = [:]
    var body = Data()
    var error: URLError.Code?
    var hangs = false
    static func html(_ text: String) -> StubReply { StubReply(headers: ["Content-Type": "text/html"], body: Data(text.utf8)) }
    static func image(_ data: Data) -> StubReply { StubReply(headers: ["Content-Type": "image/png"], body: data) }
    static func redirect(_ to: String) -> StubReply { StubReply(status: 302, headers: ["Location": to]) }
}

private final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var replies: [String: StubReply] = [:]
    nonisolated(unsafe) static var requests: [URLRequest] = []
    static let lock = NSLock()

    static func reset(_ table: [String: StubReply]) {
        lock.withLock {
            replies = table
            requests = []
        }
    }
    /// The requests to the site itself; `asked` has the one to Google's icon service too.
    static var seen: [URLRequest] { asked.filter { $0.url?.host != "www.google.com" } }
    static var asked: [URLRequest] { lock.withLock { requests } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let request = self.request
        let reply: StubReply? = Self.lock.withLock {
            Self.requests.append(request)
            return Self.replies[request.url?.absoluteString ?? ""]
        }
        guard let url = request.url, let reply else {
            return client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost)) ?? ()
        }
        if reply.hangs { return }
        if let code = reply.error { return client?.urlProtocol(self, didFailWithError: URLError(code)) ?? () }
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        if (300..<400).contains(reply.status), let location = reply.headers["Location"], let next = URL(string: location, relativeTo: url) {
            return redirectThenAnswerIfRefused(next.absoluteURL, response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func redirectThenAnswerIfRefused(_ next: URL, _ response: HTTPURLResponse) {
        client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: next), redirectResponse: response)
        // A client that refuses the redirect receives the 3xx answer itself, as with a real server.
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func stubbedFetcher(_ table: [String: StubReply]) -> IconFetcher {
    StubProtocol.reset(table)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubProtocol.self]
    return IconFetcher(configuration: configuration)
}

private func testImage(width: Int, height: Int, type: String = "public.png", frames: Int = 1) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 0.9, green: 0.2, blue: 0.2, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let out = NSMutableData()
    let destination = CGImageDestinationCreateWithData(out, type as CFString, frames, nil)!
    for _ in 0..<frames { CGImageDestinationAddImage(destination, context.makeImage()!, nil) }
    CGImageDestinationFinalize(destination)
    return out as Data
}

private func dimensions(_ png: Data) -> (Int, Int)? {
    guard let s = CGImageSourceCreateWithData(png as CFData, nil), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
        let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int
    else { return nil }
    return (w, h)
}

private let red = testImage(width: 180, height: 180)

// MARK: HTML parsing

@Test func linkTagsAreReadWithRelativeAndProtocolRelativeHrefs() {
    let html = """
        <html><head>
        <link rel="stylesheet" href="/a.css">
        <LINK REL="Shortcut Icon" HREF='/fav.png'>
        <link rel=icon href=rel/icon.png sizes="32x32">
        <link rel="icon" href="//cdn.example.com/c.png" />
        <link rel="apple-touch-icon-precomposed" href="https://x.example/t.png">
        <link rel="mask-icon" href="/mask.png">
        <link rel="icon" href="/logo.svg">
        <link rel="icon" type="image/svg+xml" href="/logo2">
        </head></html>
        """
    let base = URL(string: "https://site.example/dir/page.html")!
    let urls = IconLinks.candidates(inHTML: Data(html.utf8), base: base).map(\.absoluteString)
    #expect(urls.first == "https://x.example/t.png", "apple-touch icons come first")
    #expect(Set(urls) == [
        "https://x.example/t.png", "https://site.example/fav.png", "https://site.example/dir/rel/icon.png",
        "https://cdn.example.com/c.png",
    ])
    #expect(urls.firstIndex(of: "https://site.example/dir/rel/icon.png")! < urls.firstIndex(of: "https://site.example/fav.png")!, "a sized icon beats an unsized one")
}

@Test func theLargestSizeUpTo512WinsAndAnyOrHugeIsLast() {
    let html = """
        <link rel="icon" href="/16.png" sizes="16x16">
        <link rel="icon" href="/any.png" sizes="any">
        <link rel="icon" href="/huge.png" sizes="1024x1024">
        <link rel="icon" href="/192.png" sizes="48x48 192x192">
        <link rel="icon" href="/64.png" sizes="64x64">
        """
    let urls = IconLinks.candidates(inHTML: Data(html.utf8), base: URL(string: "https://s.example/")!).map(\.path)
    #expect(Array(urls.prefix(3)) == ["/192.png", "/64.png", "/16.png"])
    #expect(Set(urls.suffix(2)) == ["/any.png", "/huge.png"])
}

@Test func malformedHtmlGivesWhatCanBeRead() {
    let base = URL(string: "https://s.example/")!
    func hrefs(_ html: String) -> [String] { IconLinks.candidates(inHTML: Data(html.utf8), base: base).map(\.absoluteString) }
    #expect(hrefs("").isEmpty)
    #expect(hrefs("<link").isEmpty)
    #expect(hrefs("<link rel=\"icon\" href=\"/a.png").isEmpty || hrefs("<link rel=\"icon\" href=\"/a.png").count <= 1)
    #expect(hrefs("<linkx rel=icon href=/no.png><link rel=icon href=/yes.png>") == ["https://s.example/yes.png"])
    #expect(hrefs("<link rel=icon>").isEmpty)
    #expect(hrefs("<link href=/x.png>").isEmpty)
    #expect(hrefs("<link rel='icon' href='/q.png?a=1&amp;b=2'>") == ["https://s.example/q.png?a=1&b=2"])
    #expect(hrefs("<<<>>> <link rel=icon href=/ok.png> \u{0}\u{1} <link") == ["https://s.example/ok.png"])
    // Non-ASCII before the tag (lower-casing changes some scalars' length) must not crash.
    #expect(hrefs("İİİ <link rel=icon href=/i.png>") == ["https://s.example/i.png"])
    #expect(IconLinks.candidates(inHTML: Data([0xFF, 0xFE, 0x00]), base: base).isEmpty)
}

@Test func aDataUrlIconIsKeptOnlyWhenItIsABase64Image() {
    let png = testImage(width: 16, height: 16).base64EncodedString()
    let html = "<link rel=icon href=\"data:image/png;base64,\(png)\"><link rel=icon href=\"data:image/svg+xml;base64,AAAA\">"
    let urls = IconLinks.candidates(inHTML: Data(html.utf8), base: URL(string: "https://s.example/")!)
    #expect(urls.count == 1)
    #expect(IconLinks.dataURLPayload(urls[0]) == Data(base64Encoded: png))
}

// MARK: URL rules

@Test func websiteAddressesAreCheckedBeforeAnythingIsSent() {
    #expect(IconFetcher.websiteURL(from: "") == nil)
    #expect(IconFetcher.websiteURL(from: "   ") == nil)
    #expect(IconFetcher.websiteURL(from: "ftp://example.com") == nil)
    #expect(IconFetcher.websiteURL(from: "javascript:alert(1)") == nil)
    #expect(IconFetcher.websiteURL(from: "example.com/login")?.absoluteString == "https://example.com/login")
    #expect(IconFetcher.websiteURL(from: "http://example.com/x")?.absoluteString == "https://example.com/x", "never plain http to a real site")
    #expect(IconFetcher.websiteURL(from: "http://127.0.0.1:8123/p")?.absoluteString == "http://127.0.0.1:8123/p")
    #expect(IconFetcher.websiteURL(from: "https://user:pw@example.com/")?.absoluteString == "https://example.com/", "credentials are dropped")
    #expect(IconFetcher.websiteURL(from: "https://example.com/#frag")?.absoluteString == "https://example.com/")
}

@Test func privateAndLocalAddressesAreRecognised() {
    for host in ["localhost", "127.0.0.1", "10.1.2.3", "172.16.0.1", "172.31.255.1", "192.168.0.9", "169.254.1.1", "0.0.0.0", "[::1]", "::1", "fd00::1", "fe80::1", "printer.local", "foo.internal", "a.test"] {
        #expect(IconFetcher.isPrivateHost(host), "\(host)")
    }
    for host in ["example.com", "8.8.8.8", "172.32.0.1", "172.15.0.1", "192.169.0.1", "1.1.1.1", "2606:4700::1111"] {
        #expect(!IconFetcher.isPrivateHost(host), "\(host)")
    }
}

// The stub table is shared, so these run one after another.
@Suite(.serialized) struct IconFetcherNetworkTests {
    // MARK: fetching

    @Test func theIconNamedByThePageIsFetchedNormalisedAndReportedWithItsOrigin() async throws {
        let fetcher = stubbedFetcher([
            "https://one.example/login": .html("<link rel='icon' href='/small.png' sizes='16x16'><link rel='apple-touch-icon' href='/touch.png'>"),
            "https://one.example/touch.png": .image(red),
            "https://one.example/small.png": .image(testImage(width: 16, height: 16)),
        ])
        let icon = try await fetcher.fetchIcon(forWebsite: "https://one.example/login")
        #expect(icon.origin == "https://one.example")
        #expect(icon.png.count <= IconNormalizer.maxBytes)
        #expect(dimensions(icon.png)! == (64, 64))
        // Plain GETs to the site only, no cookies, no referrer, generic user agent.
        let seen = StubProtocol.seen
        #expect(seen.map(\.url?.absoluteString) == ["https://one.example/login", "https://one.example/touch.png"])
        for request in seen {
            #expect(request.httpMethod == "GET" && request.url?.host == "one.example" && request.httpBody == nil)
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil && request.value(forHTTPHeaderField: "Referer") == nil)
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.value(forHTTPHeaderField: "User-Agent") == "UrKey")
        }
    }

    @Test func withoutALinkTheFaviconIcoIsTried() async throws {
        let fetcher = stubbedFetcher([
            "https://two.example/": .html("<html>nothing</html>"),
            "https://two.example/favicon.ico": .image(red),
        ])
        let icon = try await fetcher.fetchIcon(forWebsite: "two.example/")
        #expect(icon.origin == "https://two.example")
        #expect(StubProtocol.seen.map(\.url?.path) == ["/", "/favicon.ico"])
    }

    @Test func anUndecodableFirstCandidateFallsThroughToTheNext() async throws {
        let fetcher = stubbedFetcher([
            "https://three.example/": .html("<link rel=icon href=/bad.png sizes=32x32><link rel=icon href=/logo.svg><link rel=icon href=/good.png sizes=16x16>"),
            "https://three.example/bad.png": .image(Data("<html>not an image</html>".utf8)),
            "https://three.example/good.png": .image(red),
        ])
        _ = try await fetcher.fetchIcon(forWebsite: "https://three.example/")
        #expect(StubProtocol.seen.map(\.url?.path) == ["/", "/bad.png", "/good.png"])
    }

    @Test func aPlainHttpAddressIsOnlyEverFetchedOverHttps() async throws {
        let fetcher = stubbedFetcher(["https://four.example/x": .html(""), "https://four.example/favicon.ico": .image(red)])
        _ = try await fetcher.fetchIcon(forWebsite: "http://four.example/x")
        #expect(StubProtocol.seen.allSatisfy { $0.url?.scheme == "https" })
    }

    @Test func aLocalTestHostMayUsePlainHttp() async throws {
        let fetcher = stubbedFetcher(["http://127.0.0.1:9/p": .html("<link rel=icon href=/i.png>"), "http://127.0.0.1:9/i.png": .image(red)])
        let icon = try await fetcher.fetchIcon(forWebsite: "http://127.0.0.1:9/p")
        #expect(icon.origin == "http://127.0.0.1:9")
    }

    @Test func noWebsiteNoIconAndUnreachableAreSeparateErrors() async {
        let fetcher = stubbedFetcher([
            "https://five.example/": .html("<p>none</p>"),
            "https://six.example/": StubReply(error: .cannotConnectToHost),
            "https://six.example/favicon.ico": StubReply(error: .cannotConnectToHost),
        ])
        await #expect(throws: IconFetchError.noWebsite) { try await fetcher.fetchIcon(forWebsite: "  ") }
        await #expect(throws: IconFetchError.noWebsite) { try await fetcher.fetchIcon(forWebsite: "ftp://x.example") }
        await #expect(throws: IconFetchError.noIconFound) { try await fetcher.fetchIcon(forWebsite: "https://five.example/") }
        await #expect(throws: IconFetchError.unreachable) { try await fetcher.fetchIcon(forWebsite: "https://six.example/") }
    }

    @Test func responseBodiesAreCapped() async {
        let bigHtml = String(repeating: "x", count: IconFetcher.htmlCap + 10) + "<link rel=icon href=/late.png>"
        let fetcher = stubbedFetcher([
            "https://seven.example/": .html(bigHtml),
            "https://seven.example/favicon.ico": .image(Data(count: IconFetcher.imageCap + 1)),
            "https://eight.example/": .html("<link rel=icon href=/huge.png>"),
            "https://eight.example/huge.png": .image(Data(count: IconFetcher.imageCap + 1)),
            "https://eight.example/favicon.ico": .image(Data(count: IconFetcher.imageCap + 1)),
        ])
        await #expect(throws: IconFetchError.tooLarge) { try await fetcher.fetchIcon(forWebsite: "https://seven.example/") }
        await #expect(throws: IconFetchError.tooLarge) { try await fetcher.fetchIcon(forWebsite: "https://eight.example/") }
    }

    @Test func aFailureStatusIsNoIcon() async {
        let fetcher = stubbedFetcher(["https://nine.example/": StubReply(status: 404), "https://nine.example/favicon.ico": StubReply(status: 500)])
        await #expect(throws: IconFetchError.noIconFound) { try await fetcher.fetchIcon(forWebsite: "https://nine.example/") }
    }

    // MARK: Google's icon service

    private static func google(_ host: String) -> String { "https://www.google.com/s2/favicons?domain=\(host)&sz=64" }

    @Test func googleIsAskedFirstWithTheHostNameOnly() async throws {
        let fetcher = stubbedFetcher([
            Self.google("g1.example"): .redirect("https://t1.gstatic.example/faviconV2?size=64"),
            "https://t1.gstatic.example/faviconV2?size=64": .image(red),
        ])
        let icon = try await fetcher.fetchIcon(forWebsite: "https://alice:pw@g1.example:8443/account?token=abc#x")
        #expect(icon.origin == "https://g1.example:8443" && dimensions(icon.png)! == (64, 64))
        #expect(StubProtocol.asked.map(\.url?.absoluteString) == [Self.google("g1.example"), "https://t1.gstatic.example/faviconV2?size=64"])
        #expect(StubProtocol.asked.allSatisfy { $0.value(forHTTPHeaderField: "Cookie") == nil && $0.value(forHTTPHeaderField: "Referer") == nil })
    }

    @Test func theSiteItselfIsAskedWhenGoogleHasNoIcon() async throws {
        let fetcher = stubbedFetcher([
            Self.google("g2.example"): StubReply(status: 404, body: red),
            "https://g2.example/": .html("<link rel=icon href=/i.png>"), "https://g2.example/i.png": .image(red),
        ])
        _ = try await fetcher.fetchIcon(forWebsite: "g2.example/")
        #expect(StubProtocol.seen.map(\.url?.path) == ["/", "/i.png"])
    }

    @Test func privateAndLocalHostsAreNeverNamedToGoogle() {
        for host in ["localhost", "router", "nas.local", "10.0.0.5", "192.168.1.1", "8.8.8.8", "::1", "app.internal", "x.test"] {
            #expect(IconFetcher.serviceURL(forHost: host) == nil, "\(host)")
        }
        #expect(IconFetcher.serviceURL(forHost: "GitHub.com")?.absoluteString == Self.google("github.com"))
    }

    @Test func aNetworkThatNeverAnswersEndsInTime() async {
        StubProtocol.reset([Self.google("slow.example"): StubReply(hangs: true), "https://slow.example/": StubReply(hangs: true)])
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let fetcher = IconFetcher(configuration: configuration, totalTimeout: .milliseconds(200))
        let start = ContinuousClock.now
        await #expect(throws: IconFetchError.unreachable) { try await fetcher.fetchIcon(forWebsite: "https://slow.example/") }
        #expect(ContinuousClock.now - start < .seconds(3))
    }

    // MARK: redirects

    @Test func anHttpsRedirectOnTheSameOrAnotherPublicHostIsFollowed() async throws {
        let fetcher = stubbedFetcher([
            "https://old.example/": .redirect("https://www.new.example/home"),
            "https://www.new.example/home": .html("<link rel=icon href=/i.png>"),
            "https://www.new.example/i.png": .image(red),
        ])
        let icon = try await fetcher.fetchIcon(forWebsite: "https://old.example/")
        #expect(icon.origin == "https://www.new.example")
    }

    @Test func redirectsToPlainHttpOrPrivateAddressesAreRefused() async {
        let fetcher = stubbedFetcher([
            "https://ten.example/": .redirect("http://ten.example/clear"),
            "https://ten.example/favicon.ico": .redirect("http://ten.example/clear.ico"),
            "http://ten.example/clear": .html("<link rel=icon href=/i.png>"),
            "https://eleven.example/": .redirect("https://192.168.1.1/admin"),
            "https://eleven.example/favicon.ico": .redirect("https://localhost/secret"),
            "https://twelve.example/": .html("<link rel=icon href=http://169.254.169.254/latest/meta-data>"),
            "https://twelve.example/favicon.ico": .redirect("https://[::1]/x"),
        ])
        for site in ["ten", "eleven", "twelve"] {
            await #expect(throws: IconFetchError.noIconFound) { try await fetcher.fetchIcon(forWebsite: "https://\(site).example/") }
        }
        let hosts = Set(StubProtocol.seen.compactMap(\.url?.host))
        #expect(!hosts.contains("192.168.1.1") && !hosts.contains("localhost") && !hosts.contains("169.254.169.254") && !hosts.contains("::1"))
        #expect(!StubProtocol.seen.contains { $0.url?.scheme == "http" })
    }

    @Test func moreThanThreeRedirectsStop() async {
        let fetcher = stubbedFetcher([
            "https://r.example/0": .redirect("/1"), "https://r.example/1": .redirect("/2"),
            "https://r.example/2": .redirect("/3"), "https://r.example/3": .redirect("/4"),
            "https://r.example/4": .html("<link rel=icon href=/i.png>"),
            "https://r.example/i.png": .image(red),
        ])
        await #expect(throws: IconFetchError.noIconFound) { try await fetcher.fetchIcon(forWebsite: "https://r.example/0") }
        #expect(!StubProtocol.seen.contains { $0.url?.path == "/4" })
    }

    @Test func threeRedirectsAreAllowed() async throws {
        let fetcher = stubbedFetcher([
            "https://q.example/0": .redirect("/1"), "https://q.example/1": .redirect("/2"), "https://q.example/2": .redirect("/3"),
            "https://q.example/3": .html("<link rel=icon href=/i.png>"), "https://q.example/i.png": .image(red),
        ])
        _ = try await fetcher.fetchIcon(forWebsite: "https://q.example/0")
    }

    @Test func aLocalSiteMayRedirectWithinLocalAddresses() async throws {
        let fetcher = stubbedFetcher([
            "http://127.0.0.1:9/a": .redirect("http://127.0.0.1:9/b"),
            "http://127.0.0.1:9/b": .html("<link rel=icon href=/i.png>"), "http://127.0.0.1:9/i.png": .image(red),
        ])
        _ = try await fetcher.fetchIcon(forWebsite: "http://127.0.0.1:9/a")
    }


}

// MARK: normaliser

@Test func theNormaliserScalesIntoASixtyFourSquareKeepingAspect() throws {
    let wide = try #require(IconNormalizer.normalize(testImage(width: 256, height: 64)))
    #expect(dimensions(wide)! == (64, 64))
    // Top-left pixel lies outside the scaled image, so it is transparent.
    let source = try #require(CGImageSourceCreateWithData(wide as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    var pixel = [UInt8](repeating: 0, count: 64 * 64 * 4)
    pixel.withUnsafeMutableBytes { buffer in
        let context = CGContext(data: buffer.baseAddress, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
    }
    #expect(pixel[3] == 0, "corner is transparent")
    #expect(pixel[(32 * 64 + 32) * 4 + 3] == 255, "centre is opaque")
    #expect(IconNormalizer.normalize(testImage(width: 16, height: 16)).flatMap(dimensions)! == (64, 64))
}

@Test func theNormaliserRefusesWhatIsNotAUsableImage() {
    #expect(IconNormalizer.normalize(Data()) == nil)
    #expect(IconNormalizer.normalize(Data("<svg xmlns='http://www.w3.org/2000/svg'/>".utf8)) == nil)
    #expect(IconNormalizer.normalize(Data(repeating: 0x41, count: 5000)) == nil)
    #expect(IconNormalizer.normalize(testImage(width: 2049, height: 8)) == nil, "over 2048 px")
    #expect(IconNormalizer.normalize(testImage(width: 2048, height: 8)) != nil)
    #expect(IconNormalizer.normalize(testImage(width: 20, height: 20, type: "com.compuserve.gif", frames: 2)) == nil, "animated")
    #expect(IconNormalizer.normalize(testImage(width: 20, height: 20, type: "com.compuserve.gif")) != nil)
    #expect(IconNormalizer.normalize(testImage(width: 20, height: 20, type: "public.jpeg")) != nil)
}

@Test func theNormalisedPngIsSmallMetadataFreeAndAValidPng() throws {
    let png = try #require(IconNormalizer.normalize(testImage(width: 300, height: 300, type: "public.jpeg")))
    #expect(png.count <= IconNormalizer.maxBytes)
    #expect(Array(png.prefix(8)) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
    #expect(CGImageSourceGetCount(source) == 1)
    let text = String(decoding: png, as: UTF8.self)
    #expect(!text.contains("Exif") && !text.contains("tEXt") && !text.contains("iTXt"))
}
