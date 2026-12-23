import CoreLocation
import UIKit
import XCTest
@testable import NutriCore

/// Which photo is behind the app: season, weather and time of day.
@MainActor
final class SkyBackdropTests: XCTestCase {
    private func hour(_ h: Double) -> Date { Calendar.current.startOfDay(for: .now).addingTimeInterval(h * 3600) }

    func testPartsOfTheDayFollowTheSun() {
        let rise = hour(7), set = hour(17)
        for (h, part) in [(3.0, DayPart.night), (6.0, .night), (6.5, .morning), (9.5, .morning), (12.0, .day),
                          (15.6, .evening), (17.5, .evening), (18.0, .night), (23.0, .night)] {
            XCTAssertEqual(DayPart(date: hour(h), sunrise: rise, sunset: set), part, "at \(h)")
        }
    }

    func testWithoutALocationTheSeasonSetsTheHours() {
        XCTAssertEqual(DayPart.at(hour(19), season: .winter, location: nil), .night)
        XCTAssertEqual(DayPart.at(hour(19.5), season: .summer, location: nil), .evening)
        XCTAssertEqual(DayPart.at(hour(12.5), season: .spring, location: nil), .day)
    }

    /// Longyearbyen has no sunrise at midwinter and no sunset at midsummer.
    func testPolarDayAndNight() {
        let place = CLLocation(latitude: 78.2, longitude: 15.6)
        var c = DateComponents(year: 2026, month: 12, day: 21, hour: 11); c.timeZone = TimeZone(identifier: "UTC")
        XCTAssertEqual(DayPart.at(Calendar.current.date(from: c)!, season: .winter, location: place), .night)
        c.month = 6
        XCTAssertEqual(DayPart.at(Calendar.current.date(from: c)!, season: .summer, location: place), .day)
    }

    func testWeatherCodes() {
        for (code, sky) in [(0, SkyCondition.clear), (2, .clear), (3, .cloudy), (45, .fog), (53, .rain), (67, .rain),
                            (81, .rain), (71, .snow), (86, .snow), (95, .storm)] {
            XCTAssertEqual(SkyCondition(code: code), sky, "code \(code)")
        }
        XCTAssertEqual(SkyCondition(code: nil), .clear, "no weather yet: the season's own photos")
    }

    func testSetNames() {
        XCTAssertEqual(SkyBackdrop.name(season: .winter, sky: .clear, part: .night), "winter-night")
        XCTAssertEqual(SkyBackdrop.name(season: .summer, sky: .rain, part: .evening), "rain-evening")
        XCTAssertEqual(SkyBackdrop.name(season: .summer, sky: .storm, part: .night), "storm-day")
    }

    /// Every season, weather and time of day has three or more photos, and every one of them is in the app.
    func testEveryPhotoIsThere() {
        for season in [Season.Kind.winter, .spring, .summer, .autumn] {
            for sky in SkyCondition.allCases {
                for part in DayPart.allCases {
                    let set = SkyBackdrop.name(season: season, sky: sky, part: part)
                    XCTAssertGreaterThanOrEqual(SkyBackdrop.photos[set]?.count ?? 0, 3, set)
                }
            }
        }
        for name in Set(SkyBackdrop.photos.values.flatMap { $0 }) {
            XCTAssertNotNil(UIImage(named: Backdrop(rawValue: name).blurredAssetName), name)
        }
        for scene in Backdrop.named { XCTAssertNotNil(UIImage(named: scene.blurredAssetName), scene.rawValue) }
    }

    func testNeverTheSamePhotoTwiceRunning() {
        for _ in 0..<40 {
            XCTAssertNotEqual(SkyBackdrop.pick(from: "winter-day", not: "winter-day-2").rawValue, "winter-day-2")
        }
    }
}
