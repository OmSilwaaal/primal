import AVFoundation
import XCTest
@testable import NutriCore

/// On a real iPhone only: takes a photo with the Scan camera and reports what its depth camera measured.
final class DepthHardwareTests: XCTestCase {
    func testPhotoComesWithDepth() throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Needs a real camera")
        #else
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { throw XCTSkip("Camera not allowed") }
        let camera = CameraManager()
        camera.checkPermissions()
        let running = expectation(description: "camera running")
        DispatchQueue.global().async {
            for _ in 0..<50 where !camera.session.isRunning { Thread.sleep(forTimeInterval: 0.1) }
            Thread.sleep(forTimeInterval: 1.5)   // exposure and focus settle
            running.fulfill()
        }
        wait(for: [running], timeout: 10)
        let photo = expectation(description: "photo")
        let sub = camera.$capturedPhotoData.compactMap { $0 }.sink { _ in photo.fulfill() }
        camera.capturePhoto()
        wait(for: [photo], timeout: 10)
        sub.cancel()
        print("DEPTH: \(camera.depthDiagnostics)")
        XCTAssertFalse(camera.depthDiagnostics.isEmpty, "this iPhone's camera should deliver depth")
        camera.stopSession()
        #endif
    }
}
