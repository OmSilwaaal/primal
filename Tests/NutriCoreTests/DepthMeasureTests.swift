import XCTest
import simd
@testable import NutriCore

final class DepthMeasureTests: XCTestCase {
    /// A depth map of a flat table `distance` cm away seen at `tiltDeg`, with a `blockCm`-tall box in the middle.
    private func table(distance: Float = 35, tiltDeg: Float = 0, blockCm: Float = 3, w: Int = 320, h: Int = 240,
                       fx: Float = 300) -> [Float] {
        let t = tiltDeg * .pi / 180
        // Plane through (0, 0, distance) facing the camera, tilted about the x axis.
        let n = SIMD3<Float>(0, sin(t), -cos(t))
        var depth = [Float](repeating: .nan, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let ray = SIMD3<Float>((Float(x) - Float(w) / 2) / fx, (Float(y) - Float(h) / 2) / fx, 1)
                let inBlock = abs(x - w / 2) < w / 8 && abs(y - h / 2) < h / 8
                // Points on the plane, or lifted `blockCm` towards the camera inside the block.
                let lift: Float = inBlock ? blockCm : 0
                let z = (lift - distance * cos(t)) / simd_dot(n, ray)
                depth[y * w + x] = z / 100   // metres
            }
        }
        return depth
    }

    func testOverheadTableAndBlock() throws {
        let s = try XCTUnwrap(DepthMeasure.scene(depth: table(), width: 320, height: 240, fx: 300, fy: 300, cx: 160, cy: 120))
        XCTAssertEqual(s.distanceCm, 35, accuracy: 0.5)
        XCTAssertEqual(s.tiltDeg, 0, accuracy: 2)
        XCTAssertEqual(s.tallestCm, 3, accuracy: 0.3)
        XCTAssertEqual(s.cmPerPixel, 35 / 300, accuracy: 0.003)
        XCTAssertEqual(s.heights[10 * 320 + 10], 0, accuracy: 0.2)            // the table
        XCTAssertEqual(s.heights[120 * 320 + 160], 3, accuracy: 0.3)          // the block
    }

    func testTiltedTable() throws {
        let s = try XCTUnwrap(DepthMeasure.scene(depth: table(distance: 45, tiltDeg: 40), width: 320, height: 240,
                                                 fx: 300, fy: 300, cx: 160, cy: 120))
        XCTAssertEqual(s.tiltDeg, 40, accuracy: 2)
        XCTAssertEqual(s.distanceCm, 45, accuracy: 1)
        XCTAssertEqual(s.tallestCm, 3, accuracy: 0.4)
    }

    func testNoSurfaceNoMeasurement() {
        let empty = [Float](repeating: .nan, count: 320 * 240)
        XCTAssertNil(DepthMeasure.scene(depth: empty, width: 320, height: 240, fx: 300, fy: 300, cx: 160, cy: 120))
        let tooFar = [Float](repeating: 3, count: 320 * 240)   // 3 m: a room, not a meal
        XCTAssertNil(DepthMeasure.scene(depth: tooFar, width: 320, height: 240, fx: 300, fy: 300, cx: 160, cy: 120))
    }

    func testHeightMapIsUprightPNGWithLegend() throws {
        let s = try XCTUnwrap(DepthMeasure.scene(depth: table(), width: 320, height: 240, fx: 300, fy: 300, cx: 160, cy: 120))
        let png = try XCTUnwrap(DepthMeasure.heightMapPNG(s, orientation: .right))   // a portrait photo
        let image = try XCTUnwrap(UIImage(data: png))
        XCTAssertEqual(image.size.width, 240)
        XCTAssertEqual(image.size.height, 320 + 28)
        XCTAssertLessThan(png.count, 200_000)
        let info = DepthMeasure.info(s, orientation: .right, source: "dual", png: png)
        XCTAssertEqual(info.photoSpanCm[0], 28, accuracy: 0.3)   // portrait: the short side is the width
        XCTAssertEqual(info.photoSpanCm[1], 37.3, accuracy: 0.3)
        XCTAssertEqual(info.forPhoto(longSide: 1600).pxPerCm, 1600 / 37.3, accuracy: 0.2)
    }

    func testScanBodyMatchesTheServer() throws {
        let info = DepthMeasure.Info(surfaceDistanceCm: 35, pxPerCm: 43, photoSpanCm: [28, 37.3], tallestCm: 3,
                                     tiltDeg: 0, source: "dual", heightMap: "iVBOR")
        let with = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            VitalisAI.ScanBody(image: "x", depth: info, entitlement: nil))) as! [String: Any]
        XCTAssertEqual(with["action"] as? String, "scan")
        XCTAssertEqual(Set((with["depth"] as! [String: Any]).keys),
                       ["surfaceDistanceCm", "pxPerCm", "photoSpanCm", "tallestCm", "tiltDeg", "source", "heightMap"])
        let without = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            VitalisAI.ScanBody(image: "x", entitlement: nil))) as! [String: Any]
        XCTAssertNil(without["depth"])
        XCTAssertNil(without["entitlement"])
    }

    func testMeasuringIsQuick() {
        // A full-size depth map from the two-camera iPhone depth (768 × 576).
        let depth = table(distance: 40, tiltDeg: 30, w: 768, h: 576, fx: 700)
        let start = Date()
        let s = DepthMeasure.scene(depth: depth, width: 768, height: 576, fx: 700, fy: 700, cx: 384, cy: 288)
        let ms = Date().timeIntervalSince(start) * 1000
        print("DEPTH SCENE ms=\(Int(ms))")
        XCTAssertNotNil(s)
        XCTAssertLessThan(ms, 1500)   // a debug build in the Simulator; a release build on a phone is far quicker
    }
}
