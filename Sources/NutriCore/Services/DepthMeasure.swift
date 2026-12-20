import AVFoundation
import CoreGraphics
import ImageIO
import UIKit

/// What the phone's depth camera (LiDAR on Pro iPhones, the two back cameras on others) adds to a meal photo.
///
/// The food AI judges portions from a flat photo, where a close-up of a small plate looks like a big plate of food.
/// Depth fixes the scale. On the phone, before anything is sent, this finds the surface the food sits on (the table
/// or tray: the biggest flat surface in the far part of the scene), measures how far away it is and how many photo
/// pixels make a centimetre there, and turns every depth reading into a height above that surface. The AI gets those
/// numbers and a height map image, so it measures sizes and heights instead of guessing them.
///
/// Turning depth straight into grams was tried and measured worse on weighed plates: a bowl's walls and overlapping
/// foods can't be told apart in depth alone, so the AI, which can see what each thing is, does that last step.
enum DepthMeasure {
    /// Sent with the photo; the server checks every field (DepthSchema in ai_rules.ts).
    struct Info: Codable, Equatable {
        var surfaceDistanceCm: Double
        /// Pixels per centimetre at the surface, in the photo as sent: set by `forPhoto(longSide:)`.
        var pxPerCm: Double
        /// The real width and height (upright) the photo covers at the surface, at the centre of the photo.
        var photoSpanCm: [Double]
        var tallestCm: Double
        /// How far from straight overhead the camera looks.
        var tiltDeg: Double
        /// "lidar" or "dual".
        var source: String
        /// The height map, a PNG, base64.
        var heightMap: String

        /// The same measurements for the photo after it's shrunk to `longSide` pixels.
        func forPhoto(longSide: Double) -> Info {
            var copy = self
            copy.pxPerCm = (longSide / max(photoSpanCm.max() ?? 1, 0.1) * 10).rounded() / 10
            return copy
        }
    }

    /// Heights above the surface, in the depth map's own orientation.
    struct Scene {
        /// Centimetres above the surface for each depth pixel, row by row; NaN where there's no reading.
        let heights: [Float]
        let width: Int
        let height: Int
        /// Along the camera's line of sight, at the centre of the picture.
        let distanceCm: Float
        /// Centimetres per depth pixel at the surface, at the centre of the picture.
        let cmPerPixel: Float
        let tiltDeg: Float
        let tallestCm: Float
        /// Share of pixels with a reading.
        let coverage: Float
    }

    // MARK: - The surface and the heights

    /// Finds the surface under the food and each pixel's height above it. `depth` is in metres, row by row;
    /// `fx`, `fy`, `cx`, `cy` are the camera's focal lengths and centre in depth-map pixels. Nil when there aren't
    /// enough readings or no believable surface (nothing within 10 cm to 1.5 m, or a surface seen edge-on).
    static func scene(depth: [Float], width: Int, height: Int, fx: Float, fy: Float, cx: Float, cy: Float) -> Scene? {
        guard width > 8, height > 8, depth.count == width * height, fx > 0, fy > 0 else { return nil }
        // Every reading as a point in centimetres, camera at the origin looking along +z.
        var points: [SIMD3<Float>] = []
        points.reserveCapacity(width * height / 4)
        let step = max(1, Int((Double(width * height) / 40_000).squareRoot()))   // about 40,000 points is plenty
        var valid = 0
        for y in stride(from: 0, to: height, by: step) {
            for x in stride(from: 0, to: width, by: step) {
                let z = depth[y * width + x] * 100
                guard z.isFinite, z > 10, z < 150 else { continue }
                valid += 1
                points.append(SIMD3((Float(x) - cx) * z / fx, (Float(y) - cy) * z / fy, z))
            }
        }
        guard points.count > 500 else { return nil }

        // The surface food sits on is on the far side of the scene: look for it among the further 60% of readings.
        let cut = points.map(\.z).sorted()[points.count * 2 / 5]
        let allFar = points.filter { $0.z >= cut }
        // Trying 300 surfaces against every point is slow; an even sample of 3,000 finds the same surface.
        let far = allFar.count > 3000 ? stride(from: 0, to: allFar.count, by: allFar.count / 3000).map { allFar[$0] } : allFar
        let median = points.map(\.z).sorted()[points.count / 2]
        let tolerance = max(0.4, median * 0.012)   // 4 mm, or 1.2% of the distance for noisier far readings
        var rng = SplitMix(seed: 7)
        var best: (n: SIMD3<Float>, c: Float, count: Int)?
        for _ in 0..<300 {
            let a = far[rng.next(far.count)], b = far[rng.next(far.count)], c = far[rng.next(far.count)]
            var n = simd_cross(b - a, c - a)
            let len = simd_length(n)
            guard len > 1e-4 else { continue }
            n /= len
            let d = -simd_dot(n, a)
            var count = 0
            for p in far where abs(simd_dot(n, p) + d) < tolerance { count += 1 }
            if count > best?.count ?? 0 { best = (n, d, count) }
        }
        guard var (n, c, _) = best else { return nil }
        if c < 0 { n = -n; c = -c }   // heights positive towards the camera
        // Seen nearly edge-on, a "surface" is probably a wall or the side of something: not worth measuring on.
        let tilt = acos(min(1, abs(n.z))) * 180 / .pi
        guard tilt < 70, abs(n.z) > 1e-3 else { return nil }
        let distance = c / abs(n.z)   // along the line of sight through the centre
        guard distance > 10, distance < 150 else { return nil }

        var heights = [Float](repeating: .nan, count: width * height)
        var above: [Float] = []
        above.reserveCapacity(width * height / 4)
        for y in 0..<height {
            for x in 0..<width {
                let z = depth[y * width + x] * 100
                guard z.isFinite, z > 10, z < 150 else { continue }
                let p = SIMD3((Float(x) - cx) * z / fx, (Float(y) - cy) * z / fy, z)
                let h = simd_dot(n, p) + c
                heights[y * width + x] = h
                if (x % step == 0) && (y % step == 0) { above.append(h) }
            }
        }
        above.sort()
        let tallest = above.isEmpty ? 0 : max(0, above[min(above.count - 1, Int(Float(above.count) * 0.995))])
        return Scene(heights: heights, width: width, height: height, distanceCm: distance,
                     cmPerPixel: distance / ((fx + fy) / 2), tiltDeg: tilt, tallestCm: tallest,
                     coverage: Float(valid) / Float(((height + step - 1) / step) * ((width + step - 1) / step)))
    }

    // MARK: - The height map image

    /// 1 cm colour bands from 0 to 7+ cm, black where there's no reading, with a legend underneath; turned upright.
    static let bandColours: [(UInt8, UInt8, UInt8)] = [
        (40, 40, 60), (40, 80, 160), (40, 150, 200), (60, 190, 120), (200, 210, 60), (240, 150, 40), (230, 60, 50),
        (255, 255, 255),
    ]

    static func heightMapPNG(_ scene: Scene, orientation: CGImagePropertyOrientation) -> Data? {
        let w = scene.width, h = scene.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h) {
            pixels[i * 4 + 3] = 255
            let v = scene.heights[i]
            guard v.isFinite else { continue }
            let band = min(7, max(0, Int(v.rounded(.down))))
            let (r, g, b) = bandColours[band]
            pixels[i * 4] = r; pixels[i * 4 + 1] = g; pixels[i * 4 + 2] = b
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let raw = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        let upright = UIImage(cgImage: raw, scale: 1, orientation: UIImage.Orientation(orientation))
        // At most 480 px on the long side: 1 cm bands need no more, and it keeps the upload small.
        let shrink = min(1, 480 / max(upright.size.width, upright.size.height))
        let size = CGSize(width: (upright.size.width * shrink).rounded(), height: (upright.size.height * shrink).rounded())
        let legend: CGFloat = 28
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: size.width, height: size.height + legend), format: format)
            .image { ctx in
                UIColor.black.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height + legend))
                upright.draw(in: CGRect(origin: .zero, size: size))
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: max(9, min(13, size.width / 50))), .foregroundColor: UIColor.white,
                ]
                let slot = (size.width - 12) / 8
                for (i, (r, g, b)) in bandColours.enumerated() {
                    let x = 6 + CGFloat(i) * slot
                    UIColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1).setFill()
                    ctx.fill(CGRect(x: x, y: size.height + 6, width: 16, height: 16))
                    (i < 7 ? "\(i)-\(i + 1)cm" : "7cm+").draw(at: CGPoint(x: x + 19, y: size.height + 7), withAttributes: attrs)
                }
            }
        return image.pngData()
    }

    // MARK: - From the camera

    /// The measurements for a photo, from the depth the camera delivered with it. `orientation` is the photo's EXIF
    /// orientation (the depth map comes in the sensor's orientation, like the photo's pixels). Nil when the depth
    /// isn't in real units or no surface is found: the photo then goes alone, as before.
    static func info(from depthData: AVDepthData, orientation: CGImagePropertyOrientation, source: String) -> Info? {
        guard depthData.depthDataAccuracy == .absolute, let calibration = depthData.cameraCalibrationData else { return nil }
        let converted = depthData.depthDataType == kCVPixelFormatType_DepthFloat32
            ? depthData : depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        let buffer = converted.depthDataMap
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        var depth = [Float](repeating: .nan, count: w * h)
        for y in 0..<h {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float32.self)
            for x in 0..<w { depth[y * w + x] = row[x] }
        }
        // The focal lengths are given for a reference size; scale them to the depth map.
        let k = calibration.intrinsicMatrix
        let ref = calibration.intrinsicMatrixReferenceDimensions
        guard ref.width > 0, ref.height > 0 else { return nil }
        let sx = Float(w) / Float(ref.width), sy = Float(h) / Float(ref.height)
        guard let scene = scene(depth: depth, width: w, height: h, fx: k[0][0] * sx, fy: k[1][1] * sy,
                                cx: k[2][0] * sx, cy: k[2][1] * sy),
              scene.coverage > 0.3,
              let png = heightMapPNG(scene, orientation: orientation) else { return nil }
        return info(scene, orientation: orientation, source: source, png: png)
    }

    static func info(_ scene: Scene, orientation: CGImagePropertyOrientation, source: String, png: Data) -> Info {
        let spanW = Double(Float(scene.width) * scene.cmPerPixel), spanH = Double(Float(scene.height) * scene.cmPerPixel)
        let sideways = [.left, .right, .leftMirrored, .rightMirrored].contains(orientation)
        let r1 = { (v: Double) in (v * 10).rounded() / 10 }
        let span = sideways ? [r1(spanH), r1(spanW)] : [r1(spanW), r1(spanH)]
        return Info(surfaceDistanceCm: r1(Double(scene.distanceCm)),
                    pxPerCm: r1(1 / Double(scene.cmPerPixel)),
                    photoSpanCm: span, tallestCm: r1(Double(scene.tallestCm)), tiltDeg: Double(scene.tiltDeg).rounded(),
                    source: source, heightMap: png.base64EncodedString())
    }

    /// A small fixed-seed random source, so the same depth always gives the same surface.
    struct SplitMix {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next(_ bound: Int) -> Int {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((z ^ (z >> 31)) % UInt64(bound))
        }
    }
}

extension UIImage.Orientation {
    init(_ exif: CGImagePropertyOrientation) {
        switch exif {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        }
    }
}
