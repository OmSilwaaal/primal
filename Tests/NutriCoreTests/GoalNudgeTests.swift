import XCTest
@testable import NutriCore

/// The evening alert: only when something's left, and saying what.
@MainActor
final class GoalNudgeTests: XCTestCase {
    private let today = Calendar.current.startOfDay(for: .now)
    private lazy var metrics = GoalMetric.all(goals: .default)
    private func goal(_ title: String, _ metric: String = "", _ target: Double = 0, perWeek: Int = 0) -> Goal {
        Goal(title: title, icon: "star", start: today, metric: metric, target: target, timesPerWeek: perWeek)
    }
    private func ate(kcal: Double = 0, protein: Double = 0) -> GoalLog {
        let m = MealEntry(); m.date = .now; m.calories = kcal; m.protein = protein
        return GoalLog(meals: [m])
    }

    func testSaysWhatIsLeft() {
        let say = GoalNudge.message(goals: [goal("Hit protein", "pro", 100), goal("Read")], log: ate(protein: 66.4), metrics: metrics, on: today)
        XCTAssertEqual(say, .init(title: "ᛉ 2 goals left today", body: "Hit protein, 34 g to go · Read"))
    }

    func testSilentWhenThereIsNothingToDo() {
        XCTAssertNil(GoalNudge.message(goals: [], log: ate(), metrics: metrics, on: today))
        XCTAssertNil(GoalNudge.message(goals: [goal("Hit protein", "pro", 100)], log: ate(protein: 120), metrics: metrics, on: today))
        XCTAssertNil(GoalNudge.message(goals: [goal("Fish", perWeek: 2)], log: ate(), metrics: metrics, on: today), "another day will do")
        XCTAssertNil(GoalNudge.message(goals: [goal("Energy", "cal", 2000)], log: ate(kcal: 2900), metrics: metrics, on: today), "too late to fix")
    }

    func testLongListsAreShortened() {
        let say = GoalNudge.message(goals: (1...5).map { goal("Goal \($0)") }, log: ate(), metrics: metrics, on: today)
        XCTAssertEqual(say?.title, "ᛉ 5 goals left today")
        XCTAssertEqual(say?.body.hasSuffix("and 2 more"), true)
    }
}
