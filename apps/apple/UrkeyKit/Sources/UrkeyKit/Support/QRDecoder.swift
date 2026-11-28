import CoreGraphics
import Foundation
import Vision

/// Reads QR codes out of an image, on this device only (screens.md §3.9): the image is handed to
/// Apple's Vision framework in memory and goes nowhere else. It is used to add a one-time password
/// from a saved, copied or photographed QR code.
public enum QRDecoder {
    /// The text of every QR code found in the image, in no particular order. Empty when there is none
    /// (or the image cannot be read). The decoded text can be a secret: callers must not log it.
    public static func decode(cgImage: CGImage) -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do { try handler.perform([request]) } catch { return [] }
        return (request.results ?? []).compactMap { $0.payloadStringValue }
    }

    /// The same for encoded image data (PNG, JPEG, HEIC, ...), such as a file or a photo-library item.
    public static func decode(imageData: Data) -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(data: imageData, options: [:])
        do { try handler.perform([request]) } catch { return [] }
        return (request.results ?? []).compactMap { $0.payloadStringValue }
    }
}
