import XCTest

/// The guided tour, done for real: every step is finished by using the feature it lights up.
final class TourGuideUITests: XCTestCase {
    private var app: XCUIApplication!

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = "tour-\(name)"; a.lifetime = .keepAlways; add(a)
    }

    private func expect(_ title: String, line: UInt = #line) {
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 12), "no step: \(title)", line: line)
        Thread.sleep(forTimeInterval: 0.9)
        shot(title)
    }

    /// A touch at the middle of what's lit, as a finger would (not through accessibility).
    private func press(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func button(_ start: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    private func closeSheet() {
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
        top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)),
                  withVelocity: .fast, thenHoldForDuration: 0)
    }

    /// A new guest, with nothing logged and no profile: every step can be skipped, and the trophy (which needs a
    /// profile) is passed over.
    @MainActor func testNewGuestCanSkipEveryStep() {
        app = XCUIApplication()
        app.launchArguments = ["-uiTestFresh"]
        addUIInterruptionMonitor(withDescription: "permissions") { alert in
            for name in ["Allow While Using App", "OK", "Allow"] where alert.buttons[name].exists { alert.buttons[name].tap(); return true }
            return false
        }
        app.launch()
        XCTAssertTrue(app.buttons["Skip"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Skip"].firstMatch.tap()
        XCTAssertTrue(button("I have read").waitForExistence(timeout: 5))
        button("I have read").tap()
        app.buttons["I agree"].firstMatch.tap()
        if app.buttons["Not now"].firstMatch.waitForExistence(timeout: 4), !app.staticTexts["Welcome to Avalon"].exists {
            app.buttons["Not now"].firstMatch.tap()
        }
        XCTAssertTrue(app.staticTexts["Welcome to Avalon"].waitForExistence(timeout: 12))
        app.buttons["Show me around"].tap()
        XCTAssertTrue(app.buttons["Next"].waitForExistence(timeout: 5))
        sleep(3)   // the opening animation has parted
        app.buttons["Next"].tap()
        for title in ["Log what you eat", "Track your water", "Ask Avalon", "Find real food near you", "Pick what to look for",
                      "Scan your food", "Meals and barcodes", "See your nutrients", "Turn the wheel", "Your profile"] {
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 8), title)
            Thread.sleep(forTimeInterval: 0.9)   // the last card has faded out
            app.buttons["Skip this step"].firstMatch.tap()
        }
        XCTAssertTrue(app.staticTexts["You're all set"].waitForExistence(timeout: 10))
        shot("guest-end")
    }

    @MainActor func testReplayFromSettings() {
        app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "profile", "-uiTestSettings"]
        app.launch()
        let row = button("Take the tour")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        for _ in 0..<8 where row.frame.maxY > app.frame.height - 130 { app.swipeUp(velocity: .slow) }
        shot("settings-row")
        row.tap()
        XCTAssertTrue(app.staticTexts["Welcome to Avalon"].waitForExistence(timeout: 6))
        app.buttons["Show me around"].tap()
        XCTAssertTrue(app.staticTexts["Your day at a glance"].waitForExistence(timeout: 5), "not back on Home")
        app.buttons["End tour"].tap()
        XCTAssertTrue(app.staticTexts["Your day at a glance"].waitForNonExistence(timeout: 5))
    }

    @MainActor func testWholeTour() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "home", "-showTour"]
        addUIInterruptionMonitor(withDescription: "permissions") { alert in
            for name in ["Allow While Using App", "OK", "Allow"] where alert.buttons[name].exists { alert.buttons[name].tap(); return true }
            return false
        }
        app.launch()
        expect("Welcome to Avalon")
        app.buttons["Show me around"].tap()

        expect("Your day at a glance")
        // The dimmed part doesn't respond.
        press(app.buttons["Profile"].firstMatch)
        XCTAssertTrue(app.staticTexts["Your day at a glance"].exists)
        app.buttons["Next"].tap()

        expect("Log what you eat")
        press(button("Add food"))
        sleep(2)
        shot("search")
        closeSheet()

        expect("Track your water")
        press(button("Water"))
        let add = button("Add 250 ml")
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()

        expect("Ask Avalon")
        press(button("Ask Avalon"))
        sleep(2)
        closeSheet()

        expect("Find real food near you")
        press(app.buttons["Map"].firstMatch)
        expect("Pick what to look for")
        app.buttons["Skip this step"].tap()

        expect("Scan your food")
        press(app.buttons["Scan"].firstMatch)
        expect("Meals and barcodes")
        press(app.buttons["Barcode"].firstMatch)

        expect("See your nutrients")
        press(app.buttons["Data"].firstMatch)
        expect("Turn the wheel")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.35))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.35)))

        expect("Your profile")
        press(app.buttons["Profile"].firstMatch)
        expect("Earn a weekly trophy")
        press(button("This week's trophy").exists ? button("This week's trophy") : button("No trophy yet"))
        for _ in 0..<2 { let next = app.buttons["Continue"].firstMatch; XCTAssertTrue(next.waitForExistence(timeout: 8)); sleep(1); next.tap() }
        // The last page closes with a slide.
        sleep(2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.925))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.925)))

        expect("You're all set")
        app.buttons["Start using Avalon"].tap()
        XCTAssertTrue(app.staticTexts["You're all set"].waitForNonExistence(timeout: 5))
        // Everything answers again, and the practice water wasn't kept.
        press(app.buttons["Home"].firstMatch)
        XCTAssertTrue(button("Add food").waitForExistence(timeout: 5))
        XCTAssertTrue(button("Water").label.contains("0.0"), button("Water").label)
    }
}
