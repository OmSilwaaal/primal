import XCTest
@testable import NutriCore

/// The daily brief's second page: yesterday's goals, each hit or not.
final class BriefGoalsTests: XCTestCase {
    private let cal = Calendar.current
    private func day(_ ago: Int) -> Date { cal.date(byAdding: .day, value: -ago, to: cal.startOfDay(for: .now))! }
    private func results(_ goals: [Goal], _ log: GoalLog = GoalLog(meals: [])) -> [BriefModel.GoalResult] {
        BriefModel.results(goals: goals, targets: .default, log: log)
    }

    func testTickedIsHitAndUntickedIsNot() {
        let walk = Goal(title: "Walk", icon: "figure.walk", start: day(5)), read = Goal(title: "Read", icon: "book", start: day(5))
        walk.toggle(on: day(1)); read.toggle(on: day(0)); read.toggle(on: day(2))
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: results([walk, read]).map { ($0.title, $0.hit) }), ["Walk": true, "Read": false])
    }

    func testMeasuredGoalsFollowYesterdaysLog() {
        let sun = Goal(title: "Outside", icon: "sun.max", start: day(5), metric: GoalMetric.sun, target: 30)
        XCTAssertEqual(results([sun], GoalLog(meals: [], daylight: [day(1): 31])).map(\.hit), [true])
        XCTAssertEqual(results([sun], GoalLog(meals: [], daylight: [day(1): 20, day(0): 60])).map(\.hit), [false], "close, or today, isn't a hit")
    }

    func testOnlyWhatWasDueCounts() {
        let new = Goal(title: "Starts today", icon: "star", start: day(0))
        let flexible = Goal(title: "Fish", icon: "fish", start: day(9), timesPerWeek: 2)
        XCTAssertTrue(results([new, flexible]).isEmpty, "a new goal, or one with days to spare, isn't a miss")
        flexible.toggle(on: day(1))
        XCTAssertEqual(results([new, flexible]).map(\.title), ["Fish"])
    }

    func testEverydayTargetsStandInWithoutGoals() {
        XCTAssertEqual(results([]).map(\.title), ["Calories", "Protein", "Fiber", "Water"])
        XCTAssertTrue(results([]).allSatisfy { !$0.hit })
    }

    /// Ticks and one-off dates are saved as midnight at home; hours away they still belong to the same day.
    func testTicksSurviveATimeZoneChange() {
        for hours in [-9.0, -2, 0, 1, 8] {
            let once = Goal(title: "Once", icon: "star", start: day(1), end: day(1))
            once.start = day(1).addingTimeInterval(hours * 3600); once.end = once.start
            once.doneDays = [once.start]
            XCTAssertTrue(once.isDue(on: day(1)), "\(hours) h"); XCTAssertTrue(once.isDone(on: day(1)), "\(hours) h")
            XCTAssertFalse(once.isDue(on: day(0))); XCTAssertFalse(once.isDone(on: day(2)))
            once.toggle(on: day(1))
            XCTAssertTrue(once.doneDays.isEmpty)
        }
    }

    func testTitles() {
        func page(_ hits: Bool...) -> String {
            BriefModel.goalsPage(hits.map { .init(id: UUID(), title: "G", icon: "star", hit: $0) }).title
        }
        XCTAssertEqual(page(true, false, true), "You hit 2 of 3 goals")
        XCTAssertEqual(page(true, true), "You hit both goals")
        XCTAssertEqual(page(false, false), "You didn't hit your goals")
        XCTAssertEqual(page(true), "You hit your goal")
        XCTAssertEqual(page(), "No goals yesterday")
    }
}
