import XCTest
@testable import NutriCore

/// What Home does each time it redraws (on every frame of a drag before the fix), timed the old way and the new
/// way with a realistic log: about four months of meals, a dozen a day.
@MainActor
final class HomeRedrawCostTests: XCTestCase {
    private func log(days: Int = 120, perDay: Int = 12) -> [MealEntry] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        var meals: [MealEntry] = []
        for d in 0..<days {
            for i in 0..<perDay {
                let m = MealEntry()
                m.foodName = "Meal \(i)"
                m.servingSize = 100
                m.calories = Double(150 + (i * 37) % 300)
                m.date = cal.date(byAdding: .minute, value: 8 * 60 + i * 50, to: cal.date(byAdding: .day, value: -d, to: today)!)!
                meals.append(m)
            }
        }
        return meals
    }

    private func seconds(_ frames: Int, _ body: () -> Void) -> Double {
        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0..<frames { body() }
        return (CFAbsoluteTimeGetCurrent() - start) / Double(frames)
    }

    func testHomeRedrawIsMuchCheaper() {
        let meals = log()
        let day = Date.now
        let cal = Calendar.current
        let frames = 30

        // Before: the date wheel's history built from scratch (a new formatter, every meal's day worked out), and
        // the day's meals found ~10 times by asking the calendar about every meal.
        let before = seconds(frames) {
            _ = EatingCycle(meals: meals, calorieGoal: 2000).history
            for _ in 0..<10 { _ = meals.filter { cal.isDate($0.date, inSameDayAs: day) } }
        }
        // After: the history comes from its cache, and the day's meals by comparing dates to the day's range.
        let memo = HomeDayMemo()
        _ = EatingCycle.history(meals: meals, calorieGoal: 2000)
        _ = memo.meals(on: day, from: meals)
        let after = seconds(frames) {
            _ = EatingCycle.history(meals: meals, calorieGoal: 2000)
            for _ in 0..<10 { _ = memo.meals(on: day, from: meals) }
        }
        // And when something did change (a save), working it out again once is still cheaper than before.
        let changed = seconds(frames) {
            MealLogVersion.bump()
            _ = EatingCycle.history(meals: meals, calorieGoal: 2000)
            for _ in 0..<10 { _ = memo.meals(on: day, from: meals) }
        }
        print(String(format: "HOME REDRAW after a change: %.2f ms", changed * 1000))
        print(String(format: "HOME REDRAW: before %.2f ms, after %.2f ms per redraw (%.0fx)",
                     before * 1000, after * 1000, before / after))
        XCTAssertLessThan(after * 3, before, "Home's redraw work should be well under a third of what it was")
    }

    func testCachedHistoryMatchesAndUpdates() {
        var meals = log(days: 40, perDay: 3)
        let fresh = EatingCycle(meals: meals, calorieGoal: 1500).history
        XCTAssertEqual(EatingCycle.history(meals: meals, calorieGoal: 1500), fresh)
        // A new meal today changes nothing for today's mark, but one on a past day does: the cache must notice.
        let m = MealEntry(); m.foodName = "Late snack"; m.servingSize = 100; m.calories = 900
        m.date = Calendar.current.date(byAdding: .day, value: -3, to: .now)!
        meals.append(m)
        XCTAssertEqual(EatingCycle.history(meals: meals, calorieGoal: 1500),
                       EatingCycle(meals: meals, calorieGoal: 1500).history)
        XCTAssertEqual(EatingCycle.history(meals: meals, calorieGoal: 2500),
                       EatingCycle(meals: meals, calorieGoal: 2500).history, "a new goal must be noticed")
    }

    func testDayMemoFollowsChanges() {
        let meals = log(days: 5, perDay: 4)
        let memo = HomeDayMemo()
        let today = Date.now
        XCTAssertEqual(memo.meals(on: today, from: meals).count, 4)
        // Moved to yesterday and saved: today has one fewer.
        meals.first { Calendar.current.isDateInToday($0.date) }!.date = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        MealLogVersion.bump()
        XCTAssertEqual(memo.meals(on: today, from: meals).count, 3)
        // Another day asked for: worked out for that day.
        XCTAssertEqual(memo.meals(on: Calendar.current.date(byAdding: .day, value: -1, to: today)!, from: meals).count, 5)
        // A meal added: noticed by the count.
        let m = MealEntry(); m.foodName = "Added"; m.servingSize = 100; m.date = today
        XCTAssertEqual(memo.meals(on: today, from: meals + [m]).count, 4)
    }

    func testDataTabRedrawCost() {
        let meals = log(days: 60, perDay: 12)
        let goals = NutrientGoals.default
        let today = meals.filter { Calendar.current.isDateInToday($0.date) }
        let season = SeasonalGuide.currentSeason
        let cost = seconds(20) {
            _ = DataGroupSummary.make(from: buildNutrientList(from: today, goals: goals), season: season.name,
                                      seasonal: SeasonalGuide.picks(for: season, meals: meals))
        }
        let parts = [
            ("nutrients", seconds(20) { _ = buildNutrientList(from: today, goals: goals) }),
            ("seasonal", seconds(20) { _ = SeasonalGuide.picks(for: season, meals: meals) }),
        ]
        print(String(format: "DATA REDRAW: %.2f ms per redraw", cost * 1000), parts.map { String(format: "%@ %.2f ms", $0.0, $0.1 * 1000) })
    }
}
