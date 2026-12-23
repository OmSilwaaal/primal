import XCTest

/// The water ruler only moves for a finger: it opens on 250 ml and stays there.
final class RulerUITests: XCTestCase {
    private func open() -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestTabs", "-uiTestTab", "home", "-isGuest", "YES", "-demoWeek", "-uiTestBackdrop", "forest"]
        app.launch()
        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Water'")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        sleep(1)
        // Clear of the tab bar, which would take the tap.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
        sleep(1)
        return (app, tile)
    }

    func testStaysPutUntilTouched() {
        let (app, tile) = open()
        for i in 1...5 {
            tile.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
            let ruler = app.descendants(matching: .any)["Amount"].firstMatch
            XCTAssertTrue(ruler.waitForExistence(timeout: 5))
            sleep(3)
            XCTAssertEqual(ruler.value as? String, "250 millilitres", "moved by itself, opening \(i)")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
            XCTAssertTrue(ruler.waitForNonExistence(timeout: 5))
        }
    }

    func testAFingerMovesIt() {
        let (app, tile) = open()
        tile.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        let ruler = app.descendants(matching: .any)["Amount"].firstMatch
        XCTAssertTrue(ruler.waitForExistence(timeout: 5))
        sleep(1)
        ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo: ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4)),
                   withVelocity: 200, thenHoldForDuration: 0.3)
        sleep(1)
        let moved = ruler.value as? String ?? ""
        XCTAssertNotEqual(moved, "250 millilitres", "dragging did nothing")
        XCTAssertTrue(app.buttons["Add " + moved.replacingOccurrences(of: "millilitres", with: "ml")].exists, "the button doesn't match \(moved)")
    }
}
