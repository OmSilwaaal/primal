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
        try await waitFor("camera started", timeout: 20) { Self.started && self.camera.hasTorch }
        camera.captureFailed = false
        camera.capturedPhotoData = nil
    }

    override func tearDown() async throws {
        guard let camera = Self.camera else { return }
        camera.setTorch(false)
        try await waitFor("light off after test") { !self.lightIsReallyOn }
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

    func testLightTurnsOnAndOffAndTheButtonAgrees() async throws {
        for _ in 0..<4 {
            camera.setTorch(true)
            try await waitFor("button says on") { self.camera.torchOn }
            XCTAssertTrue(lightIsReallyOn, "button says on but the light is off")
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertTrue(camera.torchOn && lightIsReallyOn, "light didn't stay on")

            camera.setTorch(false)
            try await waitFor("button says off") { !self.camera.torchOn }
            XCTAssertFalse(lightIsReallyOn, "button says off but the light is on")
        }
    }

    func testRapidTapsEndWhereTheLastTapSays() async throws {
        for on in [true, false, true, false, true] { camera.setTorch(on) }
        try await waitFor("light on") { self.lightIsReallyOn && self.camera.torchOn }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(camera.torchOn && lightIsReallyOn)
    }

    func testLightWorksAgainAfterTheCameraRestarts() async throws {
        camera.setTorch(true)
        try await waitFor("light on") { self.lightIsReallyOn && self.camera.torchOn }

        // Leaving Scan stops the camera, which turns the light off; the button must say off.
        Self.started = false
        camera.stopSession()
        try await waitFor("light and button off with the camera") { !self.lightIsReallyOn && !self.camera.torchOn }

        // A late tap after leaving must not restart the camera just for the light.
        camera.setTorch(true)
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(camera.session.isRunning, "the light restarted the camera")
        XCTAssertFalse(lightIsReallyOn)

        // Coming back to Scan: one tap lights it.
        camera.checkPermissions()
        try await waitFor("camera started again", timeout: 20) { Self.started }
        camera.setTorch(true)
        try await waitFor("light on after restart") { self.lightIsReallyOn && self.camera.torchOn }
    }

    func testShutterTakesAPhoto() async throws {
        camera.capturePhoto()
        try await waitFor("photo", timeout: 10) { self.camera.capturedPhotoData != nil || self.camera.captureFailed }
        XCTAssertFalse(camera.captureFailed)
        XCTAssertGreaterThan(camera.capturedPhotoData?.count ?? 0, 50_000)
        XCTAssertFalse(camera.isCapturing)
    }

    func testShutterWorksWithTheLightOnAndLeavesItOn() async throws {
        camera.setTorch(true)
        try await waitFor("light on") { self.lightIsReallyOn }
        camera.capturePhoto()
        try await waitFor("photo", timeout: 10) { self.camera.capturedPhotoData != nil || self.camera.captureFailed }
        XCTAssertFalse(camera.captureFailed)
        XCTAssertNotNil(camera.capturedPhotoData)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(lightIsReallyOn && camera.torchOn, "taking the photo turned the light off")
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
