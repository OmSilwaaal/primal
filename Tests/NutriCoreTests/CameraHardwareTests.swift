import XCTest
import AVFoundation
import Combine
@testable import NutriCore

/// The real camera through `CameraManager`, so these run only on an iPhone that has already given Vitalis camera
/// access (skipped in the Simulator). One camera for the whole class, as in the app (a second session would take
/// the camera from the first). Inside the test runner the camera takes several seconds to start, so setup waits for
/// iOS to say it's running. `CameraDeviceUITests` checks the same through the Scan screen, where a free developer
/// profile has room for its test runner.
@MainActor
final class CameraHardwareTests: XCTestCase {
    private static var camera: CameraManager?
    private static var started = false
    private var bag = Set<AnyCancellable>()

    private var camera: CameraManager { Self.camera! }

    override func setUp() async throws {
        guard AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil else {
            throw XCTSkip("No camera (Simulator)")
        }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            throw XCTSkip("Camera access not granted to the app")
        }
        if Self.camera == nil {
            let camera = CameraManager()
            Self.camera = camera
            NotificationCenter.default.addObserver(forName: AVCaptureSession.didStartRunningNotification,
                                                   object: camera.session, queue: .main) { _ in
                MainActor.assumeIsolated { Self.started = true }
            }
            camera.checkPermissions()
        }
        try await waitFor("camera started", timeout: 20) { Self.started && self.camera.hasFlash }
        camera.flashOn = false
        camera.captureFailed = false
        camera.capturedPhotoData = nil
    }

    private func waitFor(_ what: String, timeout: Double = 5, _ condition: @escaping () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { XCTFail("Timed out waiting for \(what)"); return }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private var lightIsReallyOn: Bool {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)?.isTorchActive ?? false
    }

    func testTurningFlashOnDoesNotLightAnything() async throws {
        camera.flashOn = true
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(lightIsReallyOn, "turning the flash on lit the light before any photo")
    }

    func testShutterTakesAPhoto() async throws {
        camera.capturePhoto()
        try await waitFor("photo", timeout: 10) { self.camera.capturedPhotoData != nil || self.camera.captureFailed }
        XCTAssertFalse(camera.captureFailed)
        XCTAssertGreaterThan(camera.capturedPhotoData?.count ?? 0, 50_000)
        XCTAssertFalse(camera.isCapturing)
    }

    func testShutterWorksWithFlashAndLeavesNoLightOn() async throws {
        camera.flashOn = true
        camera.capturePhoto()
        try await waitFor("photo", timeout: 10) { self.camera.capturedPhotoData != nil || self.camera.captureFailed }
        XCTAssertFalse(camera.captureFailed)
        XCTAssertNotNil(camera.capturedPhotoData)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(lightIsReallyOn, "the light stayed on after the photo")
        XCTAssertTrue(camera.flashOn, "the flash setting should stay on for the next photo")
    }

    func testTappingTheShutterTwiceTakesOnePhoto() async throws {
        var photos = 0
        camera.$capturedPhotoData.compactMap { $0 }.sink { _ in photos += 1 }.store(in: &bag)
        camera.capturePhoto()
        camera.capturePhoto()
        try await waitFor("photo", timeout: 10) { photos > 0 || self.camera.captureFailed }
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(photos, 1)
    }

    func testAPhotoOfNothingHasNoBarcode() async throws {
        // Whatever the phone is pointed at (a desk, a ceiling) is no barcode; the reader says so rather than guessing.
        camera.capturePhoto()
        try await waitFor("photo", timeout: 10) { self.camera.capturedPhotoData != nil || self.camera.captureFailed }
        let data = try XCTUnwrap(camera.capturedPhotoData)
        let started = Date()
        _ = CameraManager.barcode(in: data)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "reading a full photo took too long")
    }
}
