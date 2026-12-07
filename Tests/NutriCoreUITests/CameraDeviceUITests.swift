import XCTest

/// Scan on a real iPhone (skipped in the Simulator, which has no camera): the light comes on and goes off every
/// time, and comes back after leaving Scan; the shutter takes a picture in both modes, so a barcode can be
/// photographed instead of held in front of the camera until it reads. The light button only says "on" once the
/// light is really on, so its label is a true check. Run on the phone, unlocked, with camera access already allowed.
final class CameraDeviceUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("No camera in the Simulator")
        #endif
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "scan", "-isGuest", "YES"]
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
    }

    private func light(_ state: String) -> XCUIElement { app.buttons["Flash \(state)"].firstMatch }

    private func toggleLight(to state: String, from other: String) {
        let button = light(other)
        XCTAssertTrue(button.waitForExistence(timeout: 5), "light button not showing \"\(other)\"")
        XCTAssertTrue(button.isEnabled, "light button disabled")
        button.tap()
        XCTAssertTrue(light(state).waitForExistence(timeout: 3), "light didn't turn \(state)")
        // And it stays that way (nothing turns it back behind the button's back).
        sleep(1)
        XCTAssertTrue(light(state).exists, "light didn't stay \(state)")
    }

    func testLightOnAndOffRepeatedly() {
        for _ in 0..<4 {
            toggleLight(to: "on", from: "off")
            toggleLight(to: "off", from: "on")
        }
    }

    func testLightWorksAfterLeavingScanAndComingBack() {
        toggleLight(to: "on", from: "off")
        app.buttons["Close"].firstMatch.tap()
        // Leaving Scan turns the light off; back on Scan the button says so, and one tap lights it again.
        let scanTab = app.buttons["Scan"].firstMatch
        XCTAssertTrue(scanTab.waitForExistence(timeout: 5))
        scanTab.tap()
        toggleLight(to: "on", from: "off")
        toggleLight(to: "off", from: "on")
    }

    func testBarcodeShutterTakesAPicture() {
        app.buttons["Barcode"].firstMatch.tap()
        let shutter = app.buttons["Take photo of barcode"].firstMatch
        XCTAssertTrue(shutter.waitForExistence(timeout: 5), "no shutter in Barcode mode")
        shutter.tap()
        // Whatever the camera is pointed at, the photo is taken and read: a lookup, or "no barcode in that photo".
        let outcome = NSPredicate(format: "label BEGINSWITH 'Reading barcode' OR label BEGINSWITH 'No barcode in that photo' "
                                  + "OR label BEGINSWITH 'Looking up product' OR label BEGINSWITH 'Product not found'")
        XCTAssertTrue(app.staticTexts.matching(outcome).firstMatch.waitForExistence(timeout: 10), "no picture taken")
        XCTAssertFalse(app.staticTexts["Couldn't take the photo"].exists)
    }

    func testBarcodeShutterWithTheLightOn() {
        app.buttons["Barcode"].firstMatch.tap()
        toggleLight(to: "on", from: "off")
        app.buttons["Take photo of barcode"].firstMatch.tap()
        let outcome = NSPredicate(format: "label BEGINSWITH 'Reading barcode' OR label BEGINSWITH 'No barcode in that photo' "
                                  + "OR label BEGINSWITH 'Looking up product' OR label BEGINSWITH 'Product not found'")
        XCTAssertTrue(app.staticTexts.matching(outcome).firstMatch.waitForExistence(timeout: 10), "no picture taken")
        XCTAssertFalse(app.staticTexts["Couldn't take the photo"].exists)
    }

    func testMealShutterTakesAPicture() {
        let shutter = app.buttons["Capture"].firstMatch
        XCTAssertTrue(shutter.waitForExistence(timeout: 5))
        shutter.tap()
        XCTAssertTrue(app.staticTexts["Analyzing image with AI…"].waitForExistence(timeout: 10), "no picture taken")
        XCTAssertFalse(app.staticTexts["Couldn't take the photo"].exists)
    }
}
