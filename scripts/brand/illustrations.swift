// Cuts the six illustrations out of the owner's illustration sheet (docs/ux/brand.md §5) and turns
// the sheet's dark vignette into transparency, so the art sits on light and dark backgrounds.
// Usage: swift illustrations.swift <sheet.png> <out-dir> [--preview]
//        swift illustrations.swift <catalog.png> <out-dir> --catalog [--matte=plain|fill] [--preview]
//   --catalog cuts the owner's "Illustration States Catalog" (ten full-screen + nine spot pictures on a
//   near-white background) instead; see the catalog section below.
//        swift illustrations.swift <missing.png> <out-dir> --missing   (the owner's 2026-11-28 "missing" sheet:
//   create vault, recovery-key sign-in, SSH signing, generate password, import; boxes found automatically)
//   writes <out-dir>/<Name>.png (512 px square, RGBA); --preview also writes <Name>-on-white.png and
//   <Name>-on-navy.png so the matte can be judged on both backgrounds.
//
// Matte (difference matting against a smooth estimate of the neutral background):
//   alpha = |pixel - background| / |pale artwork - background|, raised to opaque for saturated blue
//   (the navy keyhole, blue outlines) because that is not on the background-to-white line;
//   colour = pixel with the background taken out (un-premultiplied), so the glow stays a soft
//   pale-blue haze instead of a grey fringe. The crop's border fades to transparent.
import AppKit
import CoreGraphics

let args = CommandLine.arguments
guard args.count >= 3, let source = NSImage(contentsOfFile: args[1])?
    .cgImage(forProposedRect: nil, context: nil, hints: nil), source.width == 1536, source.height == 1024
else { FileHandle.standardError.write(Data("usage: illustrations.swift <sheet 1536x1024> <out-dir> [--preview]\n".utf8)); exit(2) }
let outDir = URL(fileURLWithPath: args[2])
let preview = args.contains("--preview")
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

// Square cells (390 px) that stop above each baked-in caption.
let side = 390
let cells: [(name: String, x: Int, y: Int)] = [
    ("IllustrationEmptyVault", 90, 15), ("IllustrationNoResults", 565, 15), ("IllustrationSync", 1057, 15),
    ("IllustrationLocked", 90, 515), ("IllustrationGenerate", 565, 515), ("IllustrationImport", 1057, 515),
]

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
let W = source.width, H = source.height
var sheet = [UInt8](repeating: 0, count: W * H * 4)
sheet.withUnsafeMutableBytes { raw in
    let ctx = CGContext(data: raw.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                        space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(source, in: CGRect(x: 0, y: 0, width: W, height: H))
}
func px(_ x: Int, _ y: Int) -> (Double, Double, Double) {
    let i = (y * W + x) * 4
    return (Double(sheet[i]) / 255, Double(sheet[i + 1]) / 255, Double(sheet[i + 2]) / 255)
}
func smooth(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
    let t = min(max((x - e0) / (e1 - e0), 0), 1); return t * t * (3 - 2 * t)
}
/// Mean colour of a 14 px patch whose top-left is (x, y).
func patch(_ x: Int, _ y: Int) -> (Double, Double, Double) {
    var s = (0.0, 0.0, 0.0)
    for j in 0..<14 { for i in 0..<14 { let p = px(x + i, y + j); s.0 += p.0; s.1 += p.1; s.2 += p.2 } }
    return (s.0 / 196, s.1 / 196, s.2 / 196)
}
let pale = (0.90, 0.94, 1.0)   // the artwork's pale-blue body

func matte(_ cell: (name: String, x: Int, y: Int)) -> [Float] {
    // Background: bilinear blend of the four corner patches (art and glow do not reach the corners).
    let c00 = patch(cell.x, cell.y), c10 = patch(cell.x + side - 14, cell.y)
    let c01 = patch(cell.x, cell.y + side - 14), c11 = patch(cell.x + side - 14, cell.y + side - 14)
    var out = [Float](repeating: 0, count: side * side * 4)
    for j in 0..<side {
        for i in 0..<side {
            let u = Double(i) / Double(side - 1), v = Double(j) / Double(side - 1)
            func mix(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
                (a * (1 - u) + b * u) * (1 - v) + (c * (1 - u) + d * u) * v
            }
            let bg = (mix(c00.0, c10.0, c01.0, c11.0), mix(c00.1, c10.1, c01.1, c11.1), mix(c00.2, c10.2, c01.2, c11.2))
            let p = px(cell.x + i, cell.y + j)
            let d = ((p.0 - bg.0) * (p.0 - bg.0) + (p.1 - bg.1) * (p.1 - bg.1) + (p.2 - bg.2) * (p.2 - bg.2)).squareRoot()
            let dp = ((pale.0 - bg.0) * (pale.0 - bg.0) + (pale.1 - bg.1) * (pale.1 - bg.1)
                + (pale.2 - bg.2) * (pale.2 - bg.2)).squareRoot()
            let aDist = smooth(0.03, 1.0, d / dp)
            // Saturated blue (b - r) is artwork, never background.
            let chroma = p.2 - p.0
            let aSat = smooth(0.14, 0.30, chroma)
            var a = max(aDist, aSat)
            // Fade the crop border so no hard edge or caption residue remains.
            let edge = Double(min(min(i, side - 1 - i), min(j, side - 1 - j)))
            a *= smooth(0, 26, edge)
            // Colour with the background removed (un-premultiplied); saturated pixels keep their own colour.
            let ua = max(aDist, 0.02)
            var col = ((p.0 - (1 - ua) * bg.0) / ua, (p.1 - (1 - ua) * bg.1) / ua, (p.2 - (1 - ua) * bg.2) / ua)
            let keep = smooth(0.14, 0.30, chroma)
            col = (col.0 * (1 - keep) + p.0 * keep, col.1 * (1 - keep) + p.1 * keep, col.2 * (1 - keep) + p.2 * keep)
            let k = (j * side + i) * 4
            out[k] = Float(min(max(col.0, 0), 1)); out[k + 1] = Float(min(max(col.1, 0), 1))
            out[k + 2] = Float(min(max(col.2, 0), 1)); out[k + 3] = Float(a)
        }
    }
    return out
}

func image(_ data: [Float], over background: (Double, Double, Double)?, size: Int) -> CGImage {
    var bytes = [UInt8](repeating: 0, count: side * side * 4)
    for n in 0..<(side * side) {
        let r = Double(data[n * 4]), g = Double(data[n * 4 + 1]), b = Double(data[n * 4 + 2]), a = Double(data[n * 4 + 3])
        let o: (Double, Double, Double, Double)
        if let bg = background {
            o = (r * a + bg.0 * (1 - a), g * a + bg.1 * (1 - a), b * a + bg.2 * (1 - a), 1)
        } else { o = (r * a, g * a, b * a, a) }   // premultiplied
        bytes[n * 4] = UInt8((o.0 * 255).rounded()); bytes[n * 4 + 1] = UInt8((o.1 * 255).rounded())
        bytes[n * 4 + 2] = UInt8((o.2 * 255).rounded()); bytes[n * 4 + 3] = UInt8((o.3 * 255).rounded())
    }
    let native = bytes.withUnsafeMutableBytes { raw in
        CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                  space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
    }
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(native, in: CGRect(x: 0, y: 0, width: size, height: size))
    return ctx.makeImage()!
}
func write(_ image: CGImage, _ name: String) throws {
    guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { exit(1) }
    try png.write(to: outDir.appendingPathComponent(name))
}

// MARK: - Catalog (2026-11-28): 19 pictures on a near-white background, each with a baked-in caption.
// The boxes below were found by analysing the 1536x1024 catalog (non-white pixels, distance from white
// > 0.06, per cell column, limited to the rows above the captions: art rows 60-288, 395-608, 780-898),
// then padded by 8 px. Each box stops above its caption; pixels outside the box count as background, so
// no caption text can reach a crop. The picture is centred on a square canvas, then scaled to 512 px
// (full-screen) or 256 px (spot) with high-quality interpolation (the source is only ~300 px per cell).
//
// Matte, so the art works on white AND dark navy (#070B22) surfaces. Two variants, picked with --matte
// (default plain; on navy the card and window faces read as dark glass with pale-blue lines, clean edges):
//   plain: alpha = soft ramp of the distance from white (0.02 -> 0.35); colour un-matted against white.
//          Saturated blue/red/green stays opaque, pale blue becomes semi-transparent pale blue, but the
//          white faces of cards and windows turn see-through too.
//   fill:  (tried, rejected: ragged glow patches on navy) the background is the near-white region connected to the box border (flood fill, distance
//          < 0.12); only that region (plus a 2 px band around it) gets the soft ramp, everything
//          enclosed by artwork (card and window faces) stays opaque.
let catalog: [(name: String, spot: Bool, x: Int, y: Int, w: Int, h: Int)] = [
    ("IllustrationOffline", false, 31, 74, 274, 205), ("IllustrationDeviceRemoved", false, 348, 80, 263, 202),
    ("IllustrationUpdate", false, 639, 78, 259, 205), ("IllustrationKit", false, 919, 74, 284, 220),
    ("IllustrationAllClear", false, 1228, 75, 274, 217),
    ("IllustrationConflict", false, 30, 397, 289, 206), ("IllustrationWait", false, 349, 407, 248, 201),
    ("IllustrationSearchStart", false, 631, 405, 259, 203), ("IllustrationAutofillEmpty", false, 918, 400, 284, 208),
    ("IllustrationSelectItem", false, 1221, 413, 310, 195),
    ("IllustrationNoEvents", true, 33, 788, 146, 110), ("IllustrationNoSSHKeys", true, 210, 805, 134, 91),
    ("IllustrationNoKeyImported", true, 386, 793, 116, 101), ("IllustrationMenubarEmpty", true, 548, 793, 115, 102),
    ("IllustrationSingleDevice", true, 689, 783, 156, 115), ("IllustrationTypeLogin", true, 879, 805, 116, 84),
    ("IllustrationTypeNote", true, 1054, 792, 100, 105), ("IllustrationTypeSSH", true, 1215, 803, 114, 92),
    ("IllustrationBiometricOn", true, 1371, 787, 143, 111),
]

func catalogMatte(_ c: (name: String, spot: Bool, x: Int, y: Int, w: Int, h: Int), fill: Bool) -> (data: [Float], size: Int) {
    let S = max(c.w, c.h), ox = (S - c.w) / 2, oy = (S - c.h) / 2
    func dist(_ i: Int, _ j: Int) -> Double {   // distance from white; outside the box is background
        let bx = i - ox, by = j - oy
        if bx < 0 || by < 0 || bx >= c.w || by >= c.h { return 0 }
        let p = px(c.x + bx, c.y + by); return max(1 - p.0, max(1 - p.1, 1 - p.2))
    }
    // Background region (fill variant): flood fill from the canvas border through near-white pixels.
    var bgRegion = [Bool](repeating: false, count: S * S)
    if fill {
        var stack: [(Int, Int)] = []
        for i in 0..<S { for j in [0, S - 1] { stack.append((i, j)) } }
        for j in 0..<S { for i in [0, S - 1] { stack.append((i, j)) } }
        while let (i, j) = stack.popLast() {
            if i < 0 || j < 0 || i >= S || j >= S || bgRegion[j * S + i] || dist(i, j) >= 0.12 { continue }
            bgRegion[j * S + i] = true
            stack.append((i + 1, j)); stack.append((i - 1, j)); stack.append((i, j + 1)); stack.append((i, j - 1))
        }
    }
    func nearBackground(_ i: Int, _ j: Int) -> Bool {
        for dj in -2...2 { for di in -2...2 {
            let a = i + di, b = j + dj
            if a < 0 || b < 0 || a >= S || b >= S || bgRegion[b * S + a] { return true }
        } }
        return false
    }
    var out = [Float](repeating: 0, count: S * S * 4)
    for j in 0..<S {
        for i in 0..<S {
            let bx = i - ox, by = j - oy
            let p = (bx < 0 || by < 0 || bx >= c.w || by >= c.h) ? (1.0, 1.0, 1.0) : px(c.x + bx, c.y + by)
            let d = max(1 - p.0, max(1 - p.1, 1 - p.2))
            var a = smooth(0.02, 0.35, d)
            if fill && !nearBackground(i, j) { a = 1 }
            // Fade the box border (only matters where a faint glow reaches it).
            let edge = Double(min(min(bx, c.w - 1 - bx), min(by, c.h - 1 - by)))
            a *= smooth(0, 6, edge)
            let ua = max(a, 0.02)   // un-matte against white: colour = (p - (1 - a)) / a
            let col = ((p.0 - (1 - ua)) / ua, (p.1 - (1 - ua)) / ua, (p.2 - (1 - ua)) / ua)
            let k = (j * S + i) * 4
            out[k] = Float(min(max(col.0, 0), 1)); out[k + 1] = Float(min(max(col.1, 0), 1))
            out[k + 2] = Float(min(max(col.2, 0), 1)); out[k + 3] = Float(a)
        }
    }
    return (out, S)
}

func scaled(_ data: [Float], side s: Int, over background: (Double, Double, Double)?, to size: Int) -> CGImage {
    var bytes = [UInt8](repeating: 0, count: s * s * 4)
    for n in 0..<(s * s) {
        let r = Double(data[n * 4]), g = Double(data[n * 4 + 1]), b = Double(data[n * 4 + 2]), a = Double(data[n * 4 + 3])
        let o: (Double, Double, Double, Double)
        if let bg = background { o = (r * a + bg.0 * (1 - a), g * a + bg.1 * (1 - a), b * a + bg.2 * (1 - a), 1) }
        else { o = (r * a, g * a, b * a, a) }
        bytes[n * 4] = UInt8((o.0 * 255).rounded()); bytes[n * 4 + 1] = UInt8((o.1 * 255).rounded())
        bytes[n * 4 + 2] = UInt8((o.2 * 255).rounded()); bytes[n * 4 + 3] = UInt8((o.3 * 255).rounded())
    }
    let native = bytes.withUnsafeMutableBytes { raw in
        CGContext(data: raw.baseAddress, width: s, height: s, bitsPerComponent: 8, bytesPerRow: s * 4,
                  space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
    }
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(native, in: CGRect(x: 0, y: 0, width: size, height: size))
    return ctx.makeImage()!
}

// MARK: - "Missing" sheet (2026-11-28): five pictures. Each search window sits above its caption; the
// artwork's box is the non-white extent inside the window (distance from white > 0.06), padded by 8 px,
// then cut with the same plain matte as the catalog.
if args.contains("--missing") {
    let windows: [(name: String, x0: Int, x1: Int, y0: Int, y1: Int)] = [
        ("IllustrationCreate", 60, 500, 62, 335), ("IllustrationRecovery", 540, 1020, 40, 335),
        ("IllustrationSSHPrompt", 1060, 1500, 40, 335), ("IllustrationGenerate", 60, 470, 530, 790),
        ("IllustrationImport", 500, 930, 530, 790),
    ]
    for w in windows {
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in w.y0..<w.y1 { for x in w.x0..<w.x1 {
            let p = px(x, y)
            if max(1 - p.0, max(1 - p.1, 1 - p.2)) > 0.06 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
        } }
        guard maxX >= 0 else { FileHandle.standardError.write(Data("empty window \(w.name)\n".utf8)); exit(1) }
        let c = (name: w.name, spot: false, x: max(minX - 8, w.x0), y: max(minY - 8, w.y0),
                 w: min(maxX + 9, w.x1) - max(minX - 8, w.x0), h: min(maxY + 9, w.y1) - max(minY - 8, w.y0))
        let m = catalogMatte(c, fill: false)
        try write(scaled(m.data, side: m.size, over: nil, to: 512), "\(c.name).png")
        if preview {
            try write(scaled(m.data, side: m.size, over: (1, 1, 1), to: 512), "\(c.name)-on-white.png")
            try write(scaled(m.data, side: m.size, over: (0x07 / 255.0, 0x0B / 255.0, 0x22 / 255.0), to: 512), "\(c.name)-on-navy.png")
        }
        print("\(c.name): \(c.x),\(c.y) \(c.w)x\(c.h)")
    }
    exit(0)
}

if args.contains("--catalog") {
    let fill = args.contains("--matte=fill")   // plain is the shipped matte (see above)
    for c in catalog {
        let m = catalogMatte(c, fill: fill)
        let size = c.spot ? 256 : 512
        try write(scaled(m.data, side: m.size, over: nil, to: size), "\(c.name).png")
        if preview {
            try write(scaled(m.data, side: m.size, over: (1, 1, 1), to: size), "\(c.name)-on-white.png")
            try write(scaled(m.data, side: m.size, over: (0x07 / 255.0, 0x0B / 255.0, 0x22 / 255.0), to: size), "\(c.name)-on-navy.png")
        }
    }
    exit(0)
}

for cell in cells {
    let data = matte(cell)
    try write(image(data, over: nil, size: 512), "\(cell.name).png")
    if preview {
        try write(image(data, over: (1, 1, 1), size: 390), "\(cell.name)-on-white.png")
        try write(image(data, over: (0x07 / 255.0, 0x0B / 255.0, 0x22 / 255.0), size: 390), "\(cell.name)-on-navy.png")
    }
}
