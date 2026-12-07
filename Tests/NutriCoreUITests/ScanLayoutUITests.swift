import XCTest

/// After the shutter, the photo freezes on screen while "Analyzing image with AI…" shows. A phone photo is 3:4,
/// wider than the screen's shape; it must be cropped to the screen, not widen the screen and push the controls
/// off-centre. (`-uiTestAnalyzing` freezes a 3:4 photo and shows the pill, since the Simulator has no camera.)
final class ScanLayoutUITests: XCTestCase {
    func testAnalyzingKeepsTheControlsCentred() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "scan", "-uiTestAnalyzing", "-isGuest", "YES"]
        app.launch()
        let pill = app.staticTexts["Analyzing image with AI…"].firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 10))
        let screen = app.windows.firstMatch.frame
        XCTAssertEqual(pill.frame.midX, screen.midX, accuracy: 2, "the Analyzing pill is off-centre")
        for name in ["Meal", "Barcode", "Close", "Flash off"] {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.exists, name)
            XCTAssertGreaterThanOrEqual(button.frame.minX, screen.minX, "\(name) is pushed off the left edge")
            XCTAssertLessThanOrEqual(button.frame.maxX, screen.maxX, "\(name) is pushed off the right edge")
        }
        // The top bar: Close and Flash the same distance from their edges, so the bar is centred.
        let close = app.buttons["Close"].firstMatch.frame, flash = app.buttons["Flash off"].firstMatch.frame
        XCTAssertEqual(close.minX - screen.minX, screen.maxX - flash.maxX, accuracy: 2, "the top bar is off-centre")
    }
}
