import AVFoundation
import Combine
import ImageIO
import Vision

/// The back camera for Scan: a live preview, a shutter (meal photos, and barcode photos so you needn't hold the phone
/// over a barcode until it reads), live barcode reading as a shortcut, and a flash that fires only with the shutter.
final class CameraManager: NSObject, ObservableObject {
    let session = AVCaptureSession()
    @Published var isAuthorized = false
    /// Said no to the camera (rather than not asked yet).
    @Published private(set) var isDenied = false
    @Published var scannedBarcode: String? = nil
    @Published var capturedPhotoData: Data? = nil
    /// Flash for the shutter: it fires only while a photo is being taken, never as a light left on in between.
    @Published var flashOn = false
    /// Published once the camera is set up, so the flash button enables itself.
    @Published private(set) var hasFlash = false
    /// A photo is being taken: the shutter ignores taps until it's done.
    @Published private(set) var isCapturing = false
    /// The last shutter press didn't produce a photo.
    @Published var captureFailed = false
    /// What the depth camera measured for the last photo (set just before `capturedPhotoData`); nil without depth.
    @Published var capturedDepth: DepthMeasure.Info? = nil
    /// What happened with depth on the last photo, for the on-device tests.
    private(set) var depthDiagnostics = ""

    private let output = AVCaptureMetadataOutput()
    private let photoOutput = AVCapturePhotoOutput()
    private let sessionQueue = DispatchQueue(label: "camera.session.queue")

    private var isConfigured = false
    private var ignoreBarcodesUntil = Date.distantPast
    private var videoDevice: AVCaptureDevice?
    /// "lidar" or "dual" when the camera can measure depth.
    private var depthSource: String?
    /// The two-lens virtual camera's 1x (its lowest zoom is the ultra wide), so the view looks as it did.
    private var baseZoom: CGFloat = 1

    /// Product barcodes only (UPC-A is reported as EAN-13). QR/PDF417 would trigger pointless lookups.
    private static let barcodeTypes: [AVMetadataObject.ObjectType] = [.ean8, .ean13, .upce]

    // The session is started from CameraView.onAppear, not here, so the camera (and its permission
    // prompt) doesn't spin up at launch while the Scan tab is still off screen.

    func checkPermissions() {
        #if DEBUG
        // The photo-result preview needs no camera (and no permission prompt over it).
        if ProcessInfo.processInfo.arguments.contains("-uiTestPhotoMeal") { return }
        #endif
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            isAuthorized = true
            isDenied = false
            setupSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.isAuthorized = granted
                    self?.isDenied = !granted
                    if granted {
                        self?.setupSession()
                    }
                }
            }
        default:
            isAuthorized = false
            isDenied = true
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

            // A camera that can measure depth when the phone has one: LiDAR on Pro iPhones, the wide and ultra wide
            // lenses together on others. Depth tells the food AI the real size of what it sees.
            let choices: [(AVCaptureDevice.DeviceType, String?)] = [
                (.builtInLiDARDepthCamera, "lidar"), (.builtInDualWideCamera, "dual"), (.builtInDualCamera, "dual"),
                (.builtInWideAngleCamera, nil),
            ]
            var picked: (AVCaptureDevice, AVCaptureDeviceInput, String?)?
            for (type, source) in choices {
                guard let device = AVCaptureDevice.default(type, for: .video, position: .back),
                      let input = try? AVCaptureDeviceInput(device: device), self.session.canAddInput(input) else { continue }
                picked = (device, input, source)
                break
            }
            guard let (videoDevice, videoDeviceInput, source) = picked else {
                self.session.commitConfiguration()
                return
            }

            self.videoDevice = videoDevice
            self.depthSource = source
            self.session.addInput(videoDeviceInput)
            // The two-lens camera starts on the ultra wide; begin on the main lens, framed as before.
            if videoDevice.isVirtualDevice, let wide = videoDevice.virtualDeviceSwitchOverVideoZoomFactors.first {
                self.baseZoom = CGFloat(truncating: wide)
                if (try? videoDevice.lockForConfiguration()) != nil {
                    videoDevice.videoZoomFactor = self.baseZoom
                    videoDevice.unlockForConfiguration()
                }
            }

            // Barcode setup
            if self.session.canAddOutput(self.output) {
                self.session.addOutput(self.output)
                self.output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
                self.output.metadataObjectTypes = Self.barcodeTypes
            }

            // Photo setup
            if self.session.canAddOutput(self.photoOutput) {
                self.session.addOutput(self.photoOutput)
                if source != nil, self.photoOutput.isDepthDataDeliverySupported {
                    self.photoOutput.isDepthDataDeliveryEnabled = true
                }
            }
            if !self.photoOutput.isDepthDataDeliveryEnabled { self.depthSource = nil }

            self.session.commitConfiguration()
            self.isConfigured = true

            let hasFlash = videoDevice.hasFlash
            DispatchQueue.main.async { self.hasFlash = hasFlash }

            self.session.startRunning()
        }
    }

    func stopSession() {
        sessionQueue.async {
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    /// Takes a still. Ignored while one is being taken; if the camera isn't running or the photo fails,
    /// `captureFailed` says so instead of nothing happening.
    func capturePhoto() {
        guard !isCapturing else { return }
        let flash = flashOn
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
            // The flash fires only for this photo (with iOS's quick metering pre-flash just before it).
            if flash, self.photoOutput.supportedFlashModes.contains(.on) { settings.flashMode = .on }
            if self.depthSource != nil {
                settings.isDepthDataDeliveryEnabled = true
                settings.isDepthDataFiltered = true    // holes filled in smoothly
                settings.embedsDepthDataInPhoto = false
            }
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

    /// The most a pinch can zoom, as a multiple of the normal view (past 10× a photo is too soft to read).
    var maxZoom: CGFloat {
        guard let device = videoDevice, baseZoom > 0 else { return 10 }
        return min(10, device.activeFormat.videoMaxZoomFactor / baseZoom)
    }

    func setZoom(factor: CGFloat) {
        guard let device = videoDevice else { return }
        do {
            try device.lockForConfiguration()
            device.videoZoomFactor = max(baseZoom, min(factor * baseZoom, maxZoom * baseZoom))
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
        // Measured here, off the main thread (a few tens of milliseconds), while the photo is being handed over.
        var depth: DepthMeasure.Info?
        if imageData != nil, let source = depthSource {
            let orientation = (photo.metadata[kCGImagePropertyOrientation as String] as? UInt32)
                .flatMap(CGImagePropertyOrientation.init) ?? .right
            if let data = photo.depthData {
                let start = Date()
                depth = DepthMeasure.info(from: data, orientation: orientation, source: source)
                let map = data.depthDataMap
                depthDiagnostics = "source=\(source) accuracy=\(data.depthDataAccuracy == .absolute ? "absolute" : "relative") "
                    + "quality=\(data.depthDataQuality == .high ? "high" : "low") "
                    + "map=\(CVPixelBufferGetWidth(map))x\(CVPixelBufferGetHeight(map)) "
                    + "calibration=\(data.cameraCalibrationData != nil) orientation=\(orientation.rawValue) "
                    + "ms=\(Int(Date().timeIntervalSince(start) * 1000)) "
                    + (depth.map { "distance=\($0.surfaceDistanceCm)cm span=\($0.photoSpanCm) tallest=\($0.tallestCm)cm "
                        + "tilt=\($0.tiltDeg) png=\($0.heightMap.count * 3 / 4)B" } ?? "no measurement")
            } else {
                depthDiagnostics = "source=\(source) no depth delivered"
            }
        }
        DispatchQueue.main.async {
            self.isCapturing = false
            self.capturedDepth = depth
            if let imageData { self.capturedPhotoData = imageData } else { self.captureFailed = true }
        }
    }
}
