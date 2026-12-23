import XCTest
@testable import NutriCore

/// Goals that name a food tick themselves when it's logged.
@MainActor
final class FoodGoalTests: XCTestCase {
    private let today = Calendar.current.startOfDay(for: .now)
    private lazy var metrics = GoalMetric.all(goals: .default)
    private func log(_ foods: String...) -> GoalLog {
        GoalLog(meals: foods.map { let m = MealEntry(); m.foodName = $0; m.date = .now; return m })
    }

    func testFoodsCountForTheirKind() {
        let yes = [("Salmon with rice and broccoli", "fish"), ("Salmon with rice and broccoli", "vegetables"), ("Fish, tuna, light, canned in water", "fish"),
                   ("Broccoli, raw", "vegetables"), ("Chicken with fish sauce", "poultry"), ("Oatmeal with berries", "fruit"), ("Bananas, raw", "fruit"),
                   ("Egg, whole, cooked, scrambled", "eggs"), ("Beef, ground, 80% lean", "redmeat"), ("Beef, variety meats, liver, raw", "organs"),
                   ("Sardines", "fish"), ("Greek yogurt with honey", "dairy"), ("Strawberries, raw", "berries"), ("Peas, green, frozen", "vegetables")]
        for (food, kind) in yes { XCTAssertTrue(FoodKind.counts(food, for: "food:" + kind), "\(food) is \(kind)") }
        let no = [("Fish oil, cod liver", "fish"), ("Chicken with fish sauce", "fish"), ("Goldfish crackers", "fish"), ("Eggplant, raw", "eggs"), ("Egg noodles", "eggs"),
                  ("Orange juice", "fruit"), ("Almond milk", "dairy"), ("Kidney beans", "organs"), ("Coffee beans", "beans"), ("Potato chips", "vegetables"),
                  ("Pepper, black", "vegetables"), ("Apple pie", "fruit"), ("Coconut oil", "nuts")]
        for (food, kind) in no { XCTAssertFalse(FoodKind.counts(food, for: "food:" + kind), "\(food) isn't \(kind)") }
        XCTAssertTrue(FoodKind.counts("Avocados, raw", for: "food:avocado"))
        XCTAssertFalse(FoodKind.counts("Broccoli, raw", for: "food:avocado"))
    }

    func testTitlesSayWhatToFollow() {
        for (title, metric) in [("Eat fish", "food:fish"), ("To eat fish", "food:fish"), ("Eat more vegetables", "food:vegetables"), ("Veggies", "food:vegetables"),
                                ("Eat berries", "food:berries"), ("Eat salmon", "food:salmon"), ("Have an avocado", "food:avocado"), ("Hit my protein", "pro"),
                                ("Drink water", "water"), ("Enough fibre", "fib"), ("Eat organ meat", "food:organs"), ("Red meat", "food:redmeat"), ("Eat eggs", "food:eggs")] {
            XCTAssertEqual(GoalMetric.inferred(from: title, in: metrics)?.metric, metric, title)
        }
        for title in ["Eat without screens", "Less sugar", "No red meat", "Water before coffee", "Water with every meal", "Sleep by 10", "Cook at home", "Try a new food",
                      "Eat dinner together", "Avoid dairy", "Morning sun", "Walk 30 min", "Plan tomorrow's meals", ""] {
            XCTAssertNil(GoalMetric.inferred(from: title, in: metrics), title)
        }
        XCTAssertEqual(GoalMetric.inferred(from: "Eat 120 g protein", in: metrics)?.target, 120)
        XCTAssertEqual(GoalMetric.inferred(from: "Eat 3 fruits", in: metrics)?.target, 3)
    }

    func testLoggingTicksTheGoal() {
        let fish = Goal(title: "Eat fish", icon: "fish", start: today), screens = Goal(title: "Eat without screens", icon: "iphone.slash", start: today)
        GoalLinker.link([fish, screens], profile: nil)
        XCTAssertFalse(log("Oatmeal").isDone(fish, on: today))
        XCTAssertTrue(log("Oatmeal", "Salmon, baked").isDone(fish, on: today))
        XCTAssertTrue(log("Salmon, baked").isDoneByLog(fish, on: today))
        XCTAssertTrue(screens.metric.isEmpty, "only a person can say")
        let veg = Goal(title: "Two veg", icon: "carrot", start: today, metric: "food:vegetables", target: 2)
        XCTAssertFalse(log("Carrots").isDone(veg, on: today))
        XCTAssertTrue(log("Carrots", "Kale salad").isDone(veg, on: today))
    }

    func testEveryKindHasASymbol() {
        for kind in FoodKind.all { XCTAssertNotNil(UIImage(systemName: kind.icon), kind.icon) }
    }
}
