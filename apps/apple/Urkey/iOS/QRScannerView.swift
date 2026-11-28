#if os(iOS)
@preconcurrency import AVFoundation
import SwiftUI

/// A camera view that reads QR codes (screens.md §3.9). Frames stay in the capture session: nothing
/// is saved, recorded or sent, and only the decoded text leaves this view. The simulator has no
/// camera, so `onFailure(.unavailable)` is the normal result there.
struct QRScannerView: UIViewControllerRepresentable {
    enum Failure: Equatable { case denied, unavailable }

    let onCode: @MainActor (String) -> Void
    let onFailure: @MainActor (Failure) -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let controller = ScannerController()
        controller.onCode = onCode
        controller.onFailure = onFailure
        return controller
    }

    func updateUIViewController(_ controller: ScannerController, context: Context) {}

    static func dismantleUIViewController(_ controller: ScannerController, coordinator: ()) { controller.stop() }
}

/// Owns the capture session. `startRunning` blocks, so it runs off the main thread.
final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: @MainActor (String) -> Void = { _ in }
    var onFailure: @MainActor (QRScannerView.Failure) -> Void = { _ in }

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "dev.urkey.qr-scanner")
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var configured = false
    private var lastCode: String?
    private var lastCodeTime = Date.distantPast

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        Task { await begin() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    private func begin() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { return onFailure(.denied) }
        default: return onFailure(.denied)
        }
        guard !configured else { return }
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input)
        else { return onFailure(.unavailable) }
        let output = AVCaptureMetadataOutput()
        session.addInput(input)
        guard session.canAddOutput(output) else { return onFailure(.unavailable) }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer
        configured = true
        let session = session
        queue.async { session.startRunning() }
    }

    func stop() {
        let session = session
        queue.async { if session.isRunning { session.stopRunning() } }
        lastCode = nil
    }

    /// Delivered on the main queue (set above). The same code is passed on once every two seconds at most,
    /// so a code that is not usable does not flood the form while the camera still sees it.
    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection
    ) {
        let texts = objects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        MainActor.assumeIsolated {
            guard let text = texts.first else { return }
            if text == lastCode, Date().timeIntervalSince(lastCodeTime) < 2 { return }
            lastCode = text
            lastCodeTime = Date()
            onCode(text)
        }
    }
}
#endif
