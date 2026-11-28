import CoreGraphics
import CoreImage
import Foundation
import Vision

/// Reads QR codes out of an image, on this device only (screens.md §3.9): the image is handed to
/// Apple's Vision framework in memory and goes nowhere else. It is used to add a one-time password
/// from a saved, copied or photographed QR code. Where Vision cannot run a barcode request (the iOS
/// simulator has no neural engine) Core Image's QR detector takes over, so every route works there too.
public enum QRDecoder {
    /// The text of every QR code found in the image, in no particular order. Empty when there is none
    /// (or the image cannot be read). The decoded text can be a secret: callers must not log it.
    public static func decode(cgImage: CGImage) -> [String] {
        let found = vision(VNImageRequestHandler(cgImage: cgImage, options: [:]))
        return found.isEmpty ? coreImage(CIImage(cgImage: cgImage)) : found
    }

    /// The same for encoded image data (PNG, JPEG, HEIC, ...), such as a file or a photo-library item.
    public static func decode(imageData: Data) -> [String] {
        let found = vision(VNImageRequestHandler(data: imageData, options: [:]))
        if !found.isEmpty { return found }
        return CIImage(data: imageData).map(coreImage) ?? []
    }

    private static func vision(_ handler: VNImageRequestHandler) -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        do { try handler.perform([request]) } catch { return [] }
        return (request.results ?? []).compactMap { $0.payloadStringValue }
    }

    private static func coreImage(_ image: CIImage) -> [String] {
        guard let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        else { return [] }
        return detector.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    }
}
