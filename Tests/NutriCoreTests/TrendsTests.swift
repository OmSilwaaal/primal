import SwiftData
import XCTest
@testable import NutriCore

final class TrendsTests: XCTestCase {
    private let cal = Calendar.current
    private var today: Date { cal.startOfDay(for: Date(timeIntervalSince1970: 1_790_000_000)) }
    private func day(_ ago: Int, hour: Int = 0) -> Date {
        let d = cal.date(byAdding: .day, value: -ago, to: today)!
        return cal.date(bySettingHour: hour, minute: 0, second: 0, of: d)!
    }

    func testAxisDatesAreFewEvenAndInsideTheRange() {
        for days in [0, 1, 2, 3, 5, 13, 22, 30, 91, 400] {
            let marks = ChartDates.marks(from: day(days, hour: 9), to: day(0, hour: 9))
            XCTAssertLessThanOrEqual(marks.count, 4)
            XCTAssertEqual(marks.count, min(days, 3) + 1, "\(days) days")
            XCTAssertEqual(marks.first, day(days, hour: 9))
            XCTAssertEqual(Set(marks.map { cal.startOfDay(for: $0) }).count, marks.count, "a date is repeated")
            XCTAssertLessThanOrEqual(marks.last!, day(0, hour: 23))
            let gaps = zip(marks, marks.dropFirst()).map { cal.dateComponents([.day], from: $0, to: $1).day! }
            if let lo = gaps.min(), let hi = gaps.max() { XCTAssertLessThanOrEqual(hi - lo, 1, "\(days) days: uneven") }
        }
        // A range where the last weigh-in was earlier in the day than the first.
        let marks = ChartDates.marks(from: day(6, hour: 20), to: day(0, hour: 7))
        XCTAssertLessThanOrEqual(marks.last!, day(0, hour: 7))
    }

    @MainActor
    func testLinesSkipEmptyDaysAndTodayAndShareAScale() throws {
        func meal(_ ago: Int, protein: Double, kcal: Double) -> MealEntry {
            let m = MealEntry(); m.date = day(ago, hour: 12); m.foodName = "Steak"; m.protein = protein; m.calories = kcal
            return m
        }
        let meals = [meal(0, protein: 5, kcal: 90), meal(1, protein: 50, kcal: 1000), meal(1, protein: 50, kcal: 1000), meal(3, protein: 75, kcal: 1500)]
        var goals = NutrientGoals.default
        goals.protein = 100
        let lines = TrendSeries.build(log: GoalLog(meals: meals), meals: meals,
                                      weights: [(day(2, hour: 7), 74), (day(2, hour: 20), 73), (day(0, hour: 7), 72)],
                                      goalWeight: 70, goals: goals, sunGoal: 30, from: day(7), today: today)
        let protein = try XCTUnwrap(lines.first { $0.stat == .protein })
        XCTAssertEqual(protein.points, [TrendPoint(date: day(3), value: 75), TrendPoint(date: day(1), value: 100)],
                       "empty days and today's unfinished total are left out")
        XCTAssertEqual(protein.share(75), 75)
        XCTAssertEqual(protein.average, 87.5)
        let weight = try XCTUnwrap(lines.first { $0.stat == .weight })
        XCTAssertEqual(weight.points.map(\.value), [73, 72], "the day's last weigh-in, and today's counts")
        XCTAssertTrue(try XCTUnwrap(lines.first { $0.stat == .outside }).points.isEmpty)
        XCTAssertEqual(lines.count, TrendStat.allCases.count)
    }

    func testWeeksAreAveraged() {
        let s = TrendSeries(stat: .protein, target: 100, points: [
            TrendPoint(date: day(14), value: 10), TrendPoint(date: day(10), value: 30), TrendPoint(date: day(2), value: 50)])
        XCTAssertEqual(s.weekly(from: day(14)).points,
                       [TrendPoint(date: day(14), value: 20), TrendPoint(date: day(7), value: 50)])
    }

    /// However hard the flick, the wheel never passes its card and comes back (which took the number apart twice).
    @MainActor
    func testAHardFlickNeverPassesTheCard() {
        for (speed, from) in [(4.0, 0.05), (12, 0.05), (30, 0.4), (30, 0.9), (4, 0.9)] {
            let wheel = WheelPhysics()
            wheel.jump(to: from)
            wheel.release(to: 1, velocity: speed)
            var highest = 0.0
            for _ in 0..<240 { wheel.advance(by: 1.0 / 60); highest = max(highest, wheel.position) }
            XCTAssertLessThanOrEqual(highest, 1.0005, "\(speed) from \(from)")
            XCTAssertEqual(wheel.position, 1, accuracy: 1e-6)
        }
    }

    /// Stopping before letting go leaves no speed: the card settles from rest rather than lurching off.
    @MainActor
    func testAFingerThatStoppedHasNoSpeed() async throws {
        let wheel = WheelPhysics()
        wheel.jump(to: 0)
        _ = wheel.grab()
        for i in 1...6 { wheel.follow(Double(i) * 0.1); try await Task.sleep(for: .milliseconds(8)) }
        try await Task.sleep(for: .milliseconds(200))
        wheel.release(to: 1, velocity: 0)
        XCTAssertEqual(wheel.velocity, 0)
        wheel.stop()
    }

    func testAMonthIsSmoothedOverTheWeekBefore() {
        let s = TrendSeries(stat: .water, target: 3, points: [
            TrendPoint(date: day(10), value: 1), TrendPoint(date: day(5), value: 3), TrendPoint(date: day(0), value: 5)])
        XCTAssertEqual(s.smoothed().points.map(\.value), [1, 2, 4])
    }
}
