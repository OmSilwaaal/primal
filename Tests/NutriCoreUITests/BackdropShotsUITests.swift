import XCTest

/// Home over a photo from each kind of weather and time of day: everything on it must still read clearly.
final class BackdropShotsUITests: XCTestCase {
    private func shoot(_ names: [String]) {
        for name in names {
            let app = XCUIApplication()
            app.launchArguments = ["-uiTestTabs", "-uiTestTab", "home", "-isGuest", "YES", "-demoWeek", "-uiTestBackdrop", name]
            app.launch()
            XCTAssertTrue(app.buttons["Add food"].firstMatch.waitForExistence(timeout: 10))
            sleep(1)
            let a = XCTAttachment(screenshot: app.screenshot()); a.name = "tour-sky-" + name; a.lifetime = .keepAlways; add(a)
        }
    }
    func testDaytime() { shoot(["snow-day-1", "winter-day-2", "summer-day-4", "spring-day-1", "cloudy-day-4", "summer-morning-4"]) }
}
/// The photo changes by itself while the app is open.
final class BackdropChangeUITests: XCTestCase {
    func testChangesWhileOpen() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "home", "-isGuest", "YES", "-demoWeek",
                               "-uiTestBackdrop", "summer-evening-3", "-uiTestNextBackdrop", "snow-day-1"]
        app.launch()
        XCTAssertTrue(app.buttons["Add food"].firstMatch.waitForExistence(timeout: 10))
        var shots: [Data] = []
        for i in 0..<16 {
            let shot = app.screenshot(); shots.append(shot.pngRepresentation)
            let a = XCTAttachment(screenshot: shot); a.name = String(format: "tour-change-%02d", i); a.lifetime = .keepAlways; add(a)
            usleep(350_000)
        }
        XCTAssertNotEqual(shots.first, shots.last, "the photo never changed")
    }
}
/// Its own class so it can run on a second simulator.
final class BackdropNightShotsUITests: XCTestCase {
    func testDarker() {
        for name in ["winter-night-1", "summer-evening-3", "cloudy-night-3", "fog-morning-2", "snow-night-2", "storm-day-1"] {
            let app = XCUIApplication()
            app.launchArguments = ["-uiTestTabs", "-uiTestTab", "home", "-isGuest", "YES", "-demoWeek", "-uiTestBackdrop", name]
            app.launch()
            XCTAssertTrue(app.buttons["Add food"].firstMatch.waitForExistence(timeout: 10))
            sleep(1)
            let a = XCTAttachment(screenshot: app.screenshot()); a.name = "tour-sky-" + name; a.lifetime = .keepAlways; add(a)
        }
    }
}
