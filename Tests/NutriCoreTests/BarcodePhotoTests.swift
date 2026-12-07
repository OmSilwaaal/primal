import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import NutriCore

/// Barcode mode's shutter: a photo of a product barcode is read on the phone (`CameraManager.barcode(in:)`), so you
/// don't have to hold the phone over the barcode until the live scanner catches it. These draw real EAN-13 / UPC-A
/// barcodes, save them as JPEG photos the way the camera does, and read them back. The Simulator can't run Vision's
/// newest barcode model, so here they exercise the fallback reader; an iPhone uses the newer one first.
final class BarcodePhotoTests: XCTestCase {
    // MARK: Drawing EAN-13

    private static let l = ["0001101", "0011001", "0010011", "0111101", "0100011",
                            "0110001", "0101111", "0111011", "0110111", "0001011"]
    private static let g = ["0100111", "0110011", "0011011", "0100001", "0011101",
                            "0111001", "0000101", "0010001", "0001001", "0010111"]
    private static let r = ["1110010", "1100110", "1101100", "1000010", "1011100",
                            "1001110", "1010000", "1000100", "1001000", "1110100"]
    private static let parity = ["LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG",
                                 "LGGLLG", "LGGGLL", "LGLGLL", "LGLLGL", "LGGLGL"]

    /// The 95 modules of an EAN-13 (UPC-A is an EAN-13 starting with 0).
    private func modules(_ code: String) -> String {
        let d = code.compactMap { $0.wholeNumberValue }
        precondition(d.count == 13)
        let pattern = Array(Self.parity[d[0]])
        var bits = "101"
        for i in 1...6 { bits += pattern[i - 1] == "L" ? Self.l[d[i]] : Self.g[d[i]] }
        bits += "01010"
        for i in 7...12 { bits += Self.r[d[i]] }
        return bits + "101"
    }

    /// A white `canvas` with the barcode drawn at `scale` points per module, centred; turned a quarter if `sideways`.
    private func photo(of code: String, scale: Int = 4, canvas: CGSize? = nil, sideways: Bool = false) -> CGImage {
        let bits = Array(modules(code))
        let barWidth = (bits.count + 22) * scale, barHeight = 60 * scale
        let size = canvas ?? CGSize(width: barWidth + 40, height: barHeight + 40)
        let (w, h) = sideways ? (Int(size.height), Int(size.width)) : (Int(size.width), Int(size.height))
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(gray: 0, alpha: 1)
        let x0 = (Int(size.width) - barWidth) / 2 + 11 * scale, y0 = (Int(size.height) - barHeight) / 2
        for (i, bit) in bits.enumerated() where bit == "1" {
            let bar = CGRect(x: x0 + i * scale, y: y0, width: scale, height: barHeight)
            // Sideways: the same picture turned a quarter clockwise, as the sensor stores a portrait shot.
            ctx.fill(sideways ? CGRect(x: bar.minY, y: CGFloat(h) - bar.maxX, width: bar.height, height: bar.width) : bar)
        }
        return ctx.makeImage()!
    }

    /// JPEG data like the camera's: with an EXIF orientation when the pixels are stored sideways.
    private func jpeg(_ image: CGImage, orientation: CGImagePropertyOrientation = .up) -> Data {
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, [kCGImagePropertyOrientation: orientation.rawValue,
                                                 kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return data as Data
    }

    // MARK: Reading

    func testReadsAnEAN13Photo() {
        XCTAssertEqual(CameraManager.barcode(in: jpeg(photo(of: "4006381333931"))), "4006381333931")
    }

    func testReadsAUPCAPhoto() {
        // UPC-A 036000291452: lookups accept it with or without the leading 0.
        let read = CameraManager.barcode(in: jpeg(photo(of: "0036000291452")))
        XCTAssertEqual(read.map(BarcodeLookupService.normalized), BarcodeLookupService.normalized("036000291452"))
    }

    func testReadsABarcodeSmallInABigPhoto() {
        // About how big a barcode is in a 12 MP photo taken from a hand's length away.
        let image = photo(of: "4006381333931", scale: 6, canvas: CGSize(width: 3024, height: 4032))
        XCTAssertEqual(CameraManager.barcode(in: jpeg(image)), "4006381333931")
    }

    func testReadsAPortraitPhotoStoredSideways() {
        let image = photo(of: "4006381333931", scale: 5, canvas: CGSize(width: 1500, height: 2000), sideways: true)
        XCTAssertEqual(CameraManager.barcode(in: jpeg(image, orientation: .right)), "4006381333931")
    }

    func testAPhotoWithoutABarcodeReadsNothing() {
        let blank = CGContext(data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        blank.setFillColor(gray: 0.8, alpha: 1)
        blank.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        XCTAssertNil(CameraManager.barcode(in: jpeg(blank.makeImage()!)))
        XCTAssertNil(CameraManager.barcode(in: Data("not a photo".utf8)))
    }
}
