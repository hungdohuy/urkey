import CoreGraphics
import Foundation
import ImageIO

/// Turns any image the user picked or a site served into a small, metadata-free PNG for an item
/// icon (ADR 0026, data-model §1.7). Decoding is ImageIO's; the result is drawn afresh onto a
/// transparent canvas and re-encoded, so nothing from the original file (EXIF, colour profiles,
/// text chunks, extra frames) survives. Pure and offline.
public enum IconNormalizer {
    /// The decoded PNG limit of the item format (`vault_core::item::ICON_MAX_BYTES`).
    public static let maxBytes = 24 * 1024
    /// Largest source dimension accepted (guards against decompression bombs).
    public static let maxSourceDimension = 2048
    /// Output canvas sizes tried in order until the PNG fits `maxBytes`.
    static let sizes = [64, 48, 32]

    /// `nil` when `data` is not a single-frame image of at most 2048 px, or no size fits.
    /// A multi-image `.ico` is accepted (its largest image is used); animated formats are not.
    public static func normalize(_ data: Data) -> Data? {
        guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            let kind = CGImageSourceGetType(source) as String?
        else { return nil }
        if kind == "public.svg-image" { return nil }
        let count = CGImageSourceGetCount(source)
        let isIcon = kind == "com.microsoft.ico"
        guard count == 1 || (isIcon && count > 1) else { return nil }
        guard let index = bestFrame(source, count: count), let image = CGImageSourceCreateImageAtIndex(source, index, nil)
        else { return nil }
        guard image.width > 0, image.height > 0, max(image.width, image.height) <= maxSourceDimension else { return nil }
        for side in sizes {
            if let png = render(image, side: side), png.count <= maxBytes { return png }
        }
        return nil
    }

    /// The frame with the largest area whose size is within bounds (by metadata, before decoding).
    private static func bestFrame(_ source: CGImageSource, count: Int) -> Int? {
        var best: (index: Int, area: Int)?
        for index in 0..<count {
            guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
                w > 0, h > 0, max(w, h) <= maxSourceDimension
            else { continue }
            if best == nil || w * h > best!.area { best = (index, w * h) }
        }
        return best?.index
    }

    private static func render(_ image: CGImage, side: Int) -> Data? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        let scale = min(Double(side) / Double(image.width), Double(side) / Double(image.height))
        let w = Double(image.width) * scale, h = Double(image.height) * scale
        context.draw(image, in: CGRect(x: (Double(side) - w) / 2, y: (Double(side) - h) / 2, width: w, height: h))
        guard let canvas = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, canvas, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
