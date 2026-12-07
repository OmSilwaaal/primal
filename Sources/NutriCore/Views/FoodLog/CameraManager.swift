import AVFoundation
import Combine
import ImageIO
import Vision

/// The back camera for Scan: a live preview, a shutter (meal photos, and barcode photos so you needn't hold the phone
/// over a barcode until it reads), live barcode reading as a shortcut, and the light.
final class CameraManager: NSObject, ObservableObject {
    let session = AVCaptureSession()
    @Published var isAuthorized = false
    @Published var scannedBarcode: String? = nil
    @Published var capturedPhotoData: Data? = nil
    /// Whether the light is really on. It follows the device, so it stays right when iOS turns the light off
    /// (the app going to the background, the phone too hot, the camera restarting).
    @Published private(set) var torchOn = false
    /// Published once the camera is set up, so the light button enables itself.
    @Published private(set) var hasTorch = false
    /// A photo is being taken: the shutter ignores taps until it's done.
    @Published private(set) var isCapturing = false
    /// The last shutter press didn't produce a photo.
    @Published var captureFailed = false

    private let output = AVCaptureMetadataOutput()
    private let photoOutput = AVCapturePhotoOutput()
    private let sessionQueue = DispatchQueue(label: "camera.session.queue")

    private var isConfigured = false
    private var ignoreBarcodesUntil = Date.distantPast
    private var videoDevice: AVCaptureDevice?
    private var torchObservation: NSKeyValueObservation?

    /// Product barcodes only (UPC-A is reported as EAN-13). QR/PDF417 would trigger pointless lookups.
    private static let barcodeTypes: [AVMetadataObject.ObjectType] = [.ean8, .ean13, .upce]

    // The session is started from CameraView.onAppear, not here, so the camera (and its permission
    // prompt) doesn't spin up at launch while the Scan tab is still off screen.

    func checkPermissions() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            isAuthorized = true
            setupSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.isAuthorized = granted
                    if granted {
                        self?.setupSession()
                    }
                }
            }
        default:
            isAuthorized = false
        }
    }

    private func setupSession() {
        sessionQueue.async {
            if self.isConfigured {
                if !self.session.isRunning {
                    self.session.startRunning()
                }
                return
            }

            self.session.beginConfiguration()
            // Full-resolution stills, so a barcode photographed from a comfortable distance still reads.
            if self.session.canSetSessionPreset(.photo) { self.session.sessionPreset = .photo }

            guard let videoDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let videoDeviceInput = try? AVCaptureDeviceInput(device: videoDevice),
                  self.session.canAddInput(videoDeviceInput) else {
                self.session.commitConfiguration()
                return
            }

            self.videoDevice = videoDevice
            self.session.addInput(videoDeviceInput)

            // Barcode setup
            if self.session.canAddOutput(self.output) {
                self.session.addOutput(self.output)
                self.output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
                self.output.metadataObjectTypes = Self.barcodeTypes
            }

            // Photo setup
            if self.session.canAddOutput(self.photoOutput) {
                self.session.addOutput(self.photoOutput)
            }

            self.session.commitConfiguration()
            self.isConfigured = true

            // The light button follows the real light.
            let hasTorch = videoDevice.hasTorch
            self.torchObservation = videoDevice.observe(\.isTorchActive, options: [.initial, .new]) { [weak self] device, _ in
                let active = device.isTorchActive
                DispatchQueue.main.async { self?.torchOn = active }
            }
            DispatchQueue.main.async { self.hasTorch = hasTorch }

            self.session.startRunning()
        }
    }

    func stopSession() {
        torchOn = false
        sessionQueue.async {
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    /// The flash as a steady light, for scanning in the dark. It goes off with the session. `torchOn` changes when
    /// the light really does (see the device observation), so the button never claims a light that isn't shining.
    /// Runs on the camera queue, after the camera has finished starting, since starting it turns the light off.
    func setTorch(_ on: Bool) {
        guard let device = videoDevice, device.hasTorch else { return }
        sessionQueue.async {
            // Off with the camera (you've left Scan): don't restart it just for the light.
            guard self.session.isRunning || !on else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                if on {
                    // Not available when the phone is too hot, for one.
                    guard device.isTorchAvailable else { throw CocoaError(.featureUnsupported) }
                    try device.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)
                } else {
                    device.torchMode = .off
                }
            } catch {
                print("Failed to set torch: \(error.localizedDescription)")
            }
        }
    }

    /// Takes a still. Ignored while one is being taken; if the camera isn't running or the photo fails,
    /// `captureFailed` says so instead of nothing happening.
    func capturePhoto() {
        guard !isCapturing else { return }
        isCapturing = true
        captureFailed = false
        sessionQueue.async {
            guard self.session.isRunning,
                  let connection = self.photoOutput.connection(with: .video), connection.isEnabled, connection.isActive else {
                print("Photo capture unavailable: camera not running")
                DispatchQueue.main.async {
                    self.isCapturing = false
                    self.captureFailed = true
                }
                return
            }
            let settings = self.photoOutput.availablePhotoCodecTypes.contains(.jpeg)
                ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                : AVCapturePhotoSettings()
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    /// Only decode barcodes while the barcode mode is active.
    func setBarcodeScanning(_ enabled: Bool) {
        sessionQueue.async {
            self.output.metadataObjectTypes = enabled ? Self.barcodeTypes.filter { self.output.availableMetadataObjectTypes.contains($0) } : []
        }
    }

    /// Clears the current barcode and ignores re-detections for a moment so a logged item isn't instantly re-scanned.
    func resetBarcode() {
        scannedBarcode = nil
        ignoreBarcodesUntil = Date().addingTimeInterval(2)
    }

    func setZoom(factor: CGFloat) {
        guard let device = videoDevice else { return }
        do {
            try device.lockForConfiguration()
            device.videoZoomFactor = max(1.0, min(factor, device.activeFormat.videoMaxZoomFactor))
            device.unlockForConfiguration()
        } catch {
            print("Failed to set zoom: \(error.localizedDescription)")
        }
    }

    /// The product barcode in a photo (EAN-13, UPC-A, EAN-8 or UPC-E), if it has one. Reads the photo's orientation,
    /// so a portrait shot reads the same as one held sideways.
    static func barcode(in photo: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(photo as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (properties?[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init)
            ?? .up
        // The newest reader first; if it can't run (its model needs the Neural Engine, so never in the Simulator),
        // the original one, which still reads product barcodes.
        for revision in [nil, VNDetectBarcodesRequestRevision1] {
            let request = VNDetectBarcodesRequest()
            if let revision { request.revision = revision }
            request.symbologies = [.ean13, .ean8, .upce]
            do {
                try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
            } catch {
                print("Barcode read failed (revision \(request.revision)): \(error.localizedDescription)")
                continue
            }
            return best(request.results ?? [])
        }
        return nil
    }

    private static func best(_ results: [VNBarcodeObservation]) -> String? {
        results
            .filter { ($0.payloadStringValue ?? "").allSatisfy(\.isNumber) && !($0.payloadStringValue ?? "").isEmpty }
            .max { $0.confidence < $1.confidence }?
            .payloadStringValue
    }
}

extension CameraManager: AVCaptureMetadataOutputObjectsDelegate {
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        if let metadataObject = metadataObjects.first {
            guard let readableObject = metadataObject as? AVMetadataMachineReadableCodeObject,
                  let stringValue = readableObject.stringValue else { return }

            // Avoid repeatedly scanning the same barcode instantly
            if scannedBarcode != stringValue, Date() >= ignoreBarcodesUntil {
                scannedBarcode = stringValue
            }
        }
    }
}

extension CameraManager: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let imageData = error == nil ? photo.fileDataRepresentation() : nil
        if let error { print("Photo capture failed: \(error.localizedDescription)") }
        DispatchQueue.main.async {
            self.isCapturing = false
            if let imageData { self.capturedPhotoData = imageData } else { self.captureFailed = true }
        }
    }
}
