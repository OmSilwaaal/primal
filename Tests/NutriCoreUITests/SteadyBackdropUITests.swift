import XCTest

/// The photo behind Data is the one the app chose, whichever card is in the middle.
final class SteadyBackdropUITests: XCTestCase {
    func testDataKeepsTheChosenPhoto() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "data", "-isGuest", "YES", "-demoWeek", "-uiTestBackdrop", "winter-day-2"]
        app.launch()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Macros'")).firstMatch.waitForExistence(timeout: 10))
        sleep(2)
        let first = shot(app, 0)
        for i in 1...4 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.45))
                .press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.45)),
                       withVelocity: .fast, thenHoldForDuration: 0)
            sleep(2)
            let now = shot(app, i)
            // A strip of bare photo just above the tab bar, clear of the cards.
            for x in stride(from: 0.1, through: 0.9, by: 0.2) {
                XCTAssertEqual(brightness(first, x), brightness(now, x), accuracy: 0.03, "the photo changed at \(x) on card \(i)")
            }
        }
    }

    private func shot(_ app: XCUIApplication, _ i: Int) -> UIImage {
        let s = app.screenshot()
        let a = XCTAttachment(screenshot: s); a.name = "tour-steady-\(i)"; a.lifetime = .keepAlways; add(a)
        return s.image
    }

    private func brightness(_ image: UIImage, _ x: Double) -> Double {
        guard let cg = image.cgImage else { return -1 }
        let spot = CGRect(x: Double(cg.width) * x - 10, y: Double(cg.height) * 0.835, width: 20, height: 20)
        guard let part = cg.cropping(to: spot) else { return -1 }
        var px = [UInt8](repeating: 0, count: 4)
        CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(part, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Double(px[0]) + Double(px[1]) + Double(px[2])) / 765
    }
}
