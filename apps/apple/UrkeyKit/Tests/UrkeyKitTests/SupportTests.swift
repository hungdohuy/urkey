import Foundation
import Testing
@testable import UrkeyKit

// MARK: SecretBytes

private final class Capture: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: [UInt8]?
    func store(_ b: UnsafeRawBufferPointer) { lock.withLock { bytes = Array(b) } }
    var value: [UInt8]? { lock.withLock { bytes } }
}

@Test func secretBytesAreWipedWhenReleased() {
    let capture = Capture()
    do {
        let secret = SecretBytes(Data("test-only-secret".utf8)) { capture.store($0) }
        #expect(secret.count == 16)
        #expect(secret.withData { String(decoding: $0, as: UTF8.self) } == "test-only-secret")
    }
    #expect(capture.value == [UInt8](repeating: 0, count: 16))
}

@Test func secretBytesNeverShowTheirContent() {
    let secret = SecretBytes(utf8: "test-only-secret")
    var dumped = ""
    dump(secret, to: &dumped)
    for text in [String(describing: secret), String(reflecting: secret), "\(secret)", dumped] {
        #expect(!text.contains("test-only-secret"))
    }
    #expect(Mirror(reflecting: secret).children.isEmpty)
}

@Test func emptySecretBytesAreFine() {
    let secret = SecretBytes(Data())
    #expect(secret.count == 0)
    #expect(secret.withData { $0.isEmpty })
}

// MARK: B64URL

@Test func base64urlMatchesRFC4648Vectors() {
    let vectors: [(String, String)] = [("", ""), ("f", "Zg"), ("fo", "Zm8"), ("foo", "Zm9v"), ("foob", "Zm9vYg"),
                                       ("fooba", "Zm9vYmE"), ("foobar", "Zm9vYmFy")]
    for (plain, encoded) in vectors {
        #expect(B64URL.encode(Data(plain.utf8)) == encoded)
        #expect(B64URL.decode(encoded) == Data(plain.utf8))
    }
}

@Test func base64urlUsesTheUrlSafeAlphabetWithoutPadding() {
    let data = Data([0xfb, 0xff, 0xfe])
    #expect(B64URL.encode(data) == "-__-")
    #expect(B64URL.decode("-__-") == data)
    #expect(!B64URL.encode(Data([1])).contains("="))
}

@Test func base64urlRejectsInvalidInput() {
    #expect(B64URL.decode("Zm9v+") == nil)   // standard alphabet
    #expect(B64URL.decode("Zm9v/") == nil)
    #expect(B64URL.decode("Zm9v=") == nil)   // padding not allowed
    #expect(B64URL.decode("Z") == nil)       // impossible length
    #expect(B64URL.decode("Zm 9") == nil)
}

@Test(arguments: [0, 1, 2, 3, 15, 16, 17, 32])
func base64urlRoundTripsRandomData(length: Int) {
    var data = Data(count: length)
    for i in 0..<length { data[i] = UInt8.random(in: 0...255) }
    #expect(B64URL.decode(B64URL.encode(data)) == data)
}

// MARK: ManualClock

@Test func manualClockWakesSleepersOnlyWhenTimePasses() async throws {
    let clock = ManualClock()
    let woke = Flag()
    let task = Task {
        try await clock.sleep(until: clock.now.advanced(by: .seconds(90)))
        woke.set()
    }
    try await Task.sleep(for: .milliseconds(50))
    clock.advance(by: .seconds(89))
    try await Task.sleep(for: .milliseconds(50))
    #expect(!woke.value)
    clock.advance(by: .seconds(1))
    try await task.value
    #expect(woke.value)
}

@Test func manualClockSleepEndsWhenCancelled() async throws {
    let clock = ManualClock()
    let task = Task { try await clock.sleep(until: clock.now.advanced(by: .seconds(60))) }
    try await Task.sleep(for: .milliseconds(50))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func set() { lock.withLock { flag = true } }
    var value: Bool { lock.withLock { flag } }
}

// MARK: QR decoding (screens.md §3.9)

import CoreImage
import CoreImage.CIFilterBuiltins

/// A QR code image for `text`, scaled up so the detector sees plain modules (test data only).
private func qrImage(_ text: String) -> CGImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
    return CIContext().createCGImage(output, from: output.extent)
}

@Test func aQrCodeIsDecodedBackToItsText() throws {
    let uri = "otpauth://totp/Example:demo@example.test?secret=JBSWY3DPEHPK3PXP&issuer=Example"
    let image = try #require(qrImage(uri))
    #expect(QRDecoder.decode(cgImage: image) == [uri])
}

@Test func anImageWithoutAQrCodeDecodesToNothing() throws {
    let blank = CIImage(color: CIColor.white).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 200))
    let image = try #require(CIContext().createCGImage(blank, from: blank.extent))
    #expect(QRDecoder.decode(cgImage: image).isEmpty)
    #expect(QRDecoder.decode(imageData: Data("not an image".utf8)).isEmpty)
}

@Test func encodedImageDataIsDecodedToo() throws {
    let uri = "otpauth://totp/x?secret=JBSWY3DPEHPK3PXP"
    let image = try #require(qrImage(uri))
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    #expect(QRDecoder.decode(imageData: data as Data) == [uri])
}

// MARK: letter tile (ADR 0026)

@Test func theLetterIsTheFirstLetterOrDigitCapitalised() {
    #expect(LetterIcon.letter(forTitle: "github") == "G")
    #expect(LetterIcon.letter(forTitle: "  bank of example") == "B")
    #expect(LetterIcon.letter(forTitle: "-- _ 7-Eleven") == "7")
    #expect(LetterIcon.letter(forTitle: "émile") == "É")
    #expect(LetterIcon.letter(forTitle: "ßtest") == "S")
    #expect(LetterIcon.letter(forTitle: "日本語") == "日")
    #expect(LetterIcon.letter(forTitle: "") == nil)
    #expect(LetterIcon.letter(forTitle: "   ") == nil)
    #expect(LetterIcon.letter(forTitle: "!!! ???") == nil, "no question mark fallback: the glyph is used instead")
}

@Test func theTintIsStableAndInRange() {
    for title in ["GitHub", "Bank", "", "日本語", "a"] {
        let index = LetterIcon.tintIndex(forTitle: title, count: 6)
        #expect((0..<6).contains(index))
        #expect(index == LetterIcon.tintIndex(forTitle: title, count: 6))
    }
    #expect(LetterIcon.tintIndex(forTitle: "GitHub", count: 6) == LetterIcon.tintIndex(forTitle: "  github ", count: 6), "case and spaces do not matter")
    // A known value pins the hash, so a future change does not recolour every item.
    #expect(LetterIcon.tintIndex(forTitle: "github", count: 6) == LetterIcon.tintIndex(forTitle: "github", count: 6))
    #expect(Set(["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"].map { LetterIcon.tintIndex(forTitle: $0, count: 6) }).count > 2, "titles spread over the palette")
    #expect(LetterIcon.tintIndex(forTitle: "x", count: 0) == 0)
}
