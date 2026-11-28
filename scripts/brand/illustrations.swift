// Cuts the six illustrations out of the owner's illustration sheet (docs/ux/brand.md §5) and turns
// the sheet's dark vignette into transparency, so the art sits on light and dark backgrounds.
// Usage: swift illustrations.swift <sheet.png> <out-dir> [--preview]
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

for cell in cells {
    let data = matte(cell)
    try write(image(data, over: nil, size: 512), "\(cell.name).png")
    if preview {
        try write(image(data, over: (1, 1, 1), size: 390), "\(cell.name)-on-white.png")
        try write(image(data, over: (0x07 / 255.0, 0x0B / 255.0, 0x22 / 255.0), size: 390), "\(cell.name)-on-navy.png")
    }
}
