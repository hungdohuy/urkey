// Builds the 1024 px UrKey icon master from the owner's brand sheet (docs/ux/brand.md §2):
// crops the "App Icon (Dark)" artwork, fills the corners with the icon's own navy so no frame
// or glow from the sheet remains, and scales it to a full-bleed square (the OS applies the mask).
// Usage: swift icon-master.swift <brand-sheet.png> <out.png>
import AppKit
import CoreGraphics
import CoreImage

let args = CommandLine.arguments
guard args.count == 3,
      let source = NSImage(contentsOfFile: args[1])?.cgImage(forProposedRect: nil, context: nil, hints: nil)
else { FileHandle.standardError.write(Data("usage: icon-master.swift <sheet> <out>\n".utf8)); exit(2) }

// The dark app icon on the 1672x941 sheet: a 290 px square inside its rounded frame.
let crop = CGRect(x: 266, y: 490, width: 290, height: 290)
guard source.width == 1672, source.height == 941, let art = source.cropping(to: crop) else {
    FileHandle.standardError.write(Data("unexpected brand sheet size\n".utf8)); exit(1)
}

let side = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
else { exit(1) }
ctx.interpolationQuality = .high
// Background: the icon tile's own vertical navy gradient, sampled from its plain areas.
let navy = [(0x08, 0x31, 0x75), (0x04, 0x1A, 0x50), (0x01, 0x0A, 0x34)].map {
    CGColor(srgbRed: CGFloat($0.0) / 255, green: CGFloat($0.1) / 255, blue: CGFloat($0.2) / 255, alpha: 1)
}
let gradient = CGGradient(colorsSpace: space, colors: navy as CFArray, locations: [0, 0.5, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: side), end: CGPoint(x: 0, y: 0), options: [])
// The artwork, blended in through a feathered rounded mask so the sheet's frame and glow fade
// into the background instead of leaving a visible edge.
guard let background = ctx.makeImage() else { exit(1) }
let rect = CGRect(x: 0, y: 0, width: side, height: side)
let scaledArt = CIImage(cgImage: art).transformed(by: CGAffineTransform(
    scaleX: CGFloat(side) / crop.width, y: CGFloat(side) / crop.height))
let maskShape = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
    "inputExtent": CIVector(cgRect: rect.insetBy(dx: 70, dy: 70)), "inputRadius": 220,
    "inputColor": CIColor.white,
])!.outputImage!
let mask = maskShape
    .composited(over: CIImage(color: .black).cropped(to: rect))
    .applyingGaussianBlur(sigma: 28).cropped(to: rect)
let blended = scaledArt.applyingFilter("CIBlendWithMask", parameters: [
    kCIInputBackgroundImageKey: CIImage(cgImage: background), kCIInputMaskImageKey: mask,
]).cropped(to: rect)
let ci = CIContext(options: [.workingColorSpace: space, .outputColorSpace: space])
guard let composed = ci.createCGImage(blended, from: rect) else { exit(1) }
ctx.draw(composed, in: rect)

guard let image = ctx.makeImage(),
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
else { exit(1) }
try png.write(to: URL(fileURLWithPath: args[2]))
