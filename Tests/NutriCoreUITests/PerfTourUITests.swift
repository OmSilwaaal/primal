import XCTest

/// Drives the busiest interactions (tab switches, scrolling, sheets, pushed screens, the Data wheel) with the app's
/// hitch log on (`-hitchLog`, debug builds), printing "PERFMARK <unix time> <step>" before each step. Line those up
/// with Documents/hitches.txt in the app's container to see which interaction drops frames.
final class PerfTourUITests: XCTestCase {
    private var app: XCUIApplication!

    private func mark(_ step: String) {
        print(String(format: "PERFMARK %.3f %@", Date().timeIntervalSince1970, step))
    }

    private func tab(_ name: String) {
        mark("tab \(name)")
        app.buttons[name].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.2)
    }

    /// Only the kept-alive tab switches (each tab built once first), for sampling what a switch costs.
    func testTabSwitches() {
        app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "home", "-hitchLog", "-isGuest", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Data"].firstMatch.waitForExistence(timeout: 10))
        for t in ["Data", "Profile", "Home"] { tab(t) }
        Thread.sleep(forTimeInterval: 2)
        mark("idle home")
        Thread.sleep(forTimeInterval: 1)
        for _ in 0..<6 { for t in ["Data", "Profile", "Home"] { tab(t) } }
        mark("end")
    }

    /// The page swipes, Ask's blur, the glasses and the opening animation.
    func testNewMotion() {
        app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "home", "-hitchLog", "-showTour"]
        app.launch()
        XCTAssertTrue(app.buttons["Not now"].firstMatch.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1.5)
        mark("opener"); app.buttons["Not now"].firstMatch.tap(); Thread.sleep(forTimeInterval: 3.5)
        func swipe(_ from: Double, _ to: Double, _ y: Double) {
            app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: y))
                .press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: y)), withVelocity: 500, thenHoldForDuration: 0)
            Thread.sleep(forTimeInterval: 1.8)
        }
        for round in 1...2 {
            mark("swipe home-map \(round)"); swipe(0.8, 0.3, 0.45)
            mark("swipe map-scan \(round)"); swipe(0.99, 0.4, 0.45)
            mark("swipe scan-data \(round)"); swipe(0.8, 0.3, 0.5)
            mark("swipe data-profile \(round)"); swipe(0.8, 0.3, 0.1)
            mark("swipe profile-data \(round)"); swipe(0.2, 0.7, 0.6)
            mark("tab back"); app.buttons["Home"].firstMatch.tap(); Thread.sleep(forTimeInterval: 1.5)
        }
        for round in 1...2 {
            mark("ask open \(round)"); app.buttons["Ask Avalon"].firstMatch.tap(); Thread.sleep(forTimeInterval: 1.5)
            mark("ask close \(round)"); app.buttons["Close"].firstMatch.tap(); Thread.sleep(forTimeInterval: 1.5)
        }
        mark("water sheet"); app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'water'")).firstMatch.tap(); Thread.sleep(forTimeInterval: 1.8)
        mark("water ruler"); app.descendants(matching: .any)["Amount"].firstMatch.swipeLeft(); Thread.sleep(forTimeInterval: 1.5)
        mark("end")
    }

    func testTour() {
        app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "home", "-hitchLog", "-isGuest", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Data"].firstMatch.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 3)
        mark("idle home")
        Thread.sleep(forTimeInterval: 3)

        // Tab switches, both ways, twice (the first visit builds each tab; the second is the kept-alive switch).
        for round in 1...2 {
            mark("round \(round)")
            for t in ["Data", "Profile", "Home", "Map", "Home", "Scan", "Home"] { tab(t) }
        }

        // Home: scroll, open search, dismiss.
        mark("home scroll")
        app.swipeUp(); app.swipeUp(); app.swipeDown(); app.swipeDown()
        Thread.sleep(forTimeInterval: 1)
        mark("search open")
        app.buttons["Log food"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.5)
        mark("search type")
        let field = app.textFields["Search foods"].firstMatch
        if field.waitForExistence(timeout: 3) {
            field.tap(); field.typeText("egg")
            Thread.sleep(forTimeInterval: 3)
        }
        mark("search close")
        app.swipeDown(velocity: .fast)
        Thread.sleep(forTimeInterval: 1.5)

        // Data: turn the wheel, open a card's sheet.
        tab("Data")
        mark("data wheel")
        for _ in 0..<3 { app.swipeLeft(); Thread.sleep(forTimeInterval: 0.8) }
        for _ in 0..<3 { app.swipeRight(); Thread.sleep(forTimeInterval: 0.8) }
        mark("data sheet")
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Macros'")).firstMatch
        if card.waitForExistence(timeout: 3) {
            card.tap(); Thread.sleep(forTimeInterval: 1.5)
            app.swipeUp(); Thread.sleep(forTimeInterval: 0.8)
            mark("data sheet close")
            app.swipeDown(velocity: .fast); app.swipeDown(velocity: .fast)
            Thread.sleep(forTimeInterval: 1.5)
        }

        // Profile: scroll, push Settings, back.
        tab("Profile")
        mark("profile scroll")
        app.swipeUp(); app.swipeUp(); app.swipeUp(); app.swipeDown(); app.swipeDown(); app.swipeDown()
        Thread.sleep(forTimeInterval: 1)
        mark("settings push")
        let settings = app.buttons["Settings"].firstMatch
        if settings.waitForExistence(timeout: 3) {
            settings.tap(); Thread.sleep(forTimeInterval: 1.5)
            app.swipeUp(); app.swipeDown()
            mark("settings pop")
            // Back with the edge swipe.
            let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
            edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
            Thread.sleep(forTimeInterval: 1.5)
        }
        mark("end")
    }
}
