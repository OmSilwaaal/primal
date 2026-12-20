import XCTest
@testable import NutriCore

/// Photo estimates start from each person's own logged portions (`PortionLearning`).
final class PortionLearningTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: "PortionLearningTests")
        defaults.removePersistentDomain(forName: "PortionLearningTests")
    }

    private func item(_ name: String, _ grams: Double, count: Double? = nil, inferred: Bool = false) -> PhotoMeal.Item {
        PhotoMeal.Item(name: name, usdaQuery: name, grams: grams, raw: false, kcal: grams * 2, protein: grams * 0.1,
                       carbs: grams * 0.2, fat: grams * 0.05, count: count, unit: count == nil ? nil : "egg",
                       inferred: inferred)
    }

    func testNothingChangesUntilThereIsEnoughToGoOn() {
        PortionLearning.record([(item("Rice", 200), 100), (item("Chicken", 150), 75)], factorUsed: 1, defaults)
        XCTAssertEqual(PortionLearning.samples(defaults).count, 2)
        XCTAssertEqual(PortionLearning.factor(defaults), 1)
    }

    func testConsistentTrimmingLowersLaterEstimatesCautiously() {
        // Six foods each logged at 70% of the AI's estimate.
        let logged = (0..<6).map { (item("Food \($0)", 100), 70.0) }
        PortionLearning.record(logged, factorUsed: 1, defaults)
        let factor = PortionLearning.factor(defaults)
        XCTAssertLessThan(factor, 1)
        XCTAssertGreaterThan(factor, 0.7, "pulled towards no change with only six foods")
        XCTAssertEqual(factor, exp(log(0.7) * 6 / 16), accuracy: 0.001)
    }

    func testNeverMovesMoreThanAThird() {
        XCTAssertEqual(PortionLearning.factor(samples: Array(repeating: log(0.3), count: 40)), 0.75)
        XCTAssertEqual(PortionLearning.factor(samples: Array(repeating: log(3), count: 40)), 1.33)
    }

    func testLearnsFromTheAIsOwnEstimateNotTheScaledOne() {
        // Scaled to 0.8 and logged unchanged: the person agreed with 80% of the AI's estimate.
        let shown = PortionLearning.adjust([item("Rice", 200)], by: 0.8)[0]
        XCTAssertEqual(shown.grams, 160)
        PortionLearning.record([(shown, 160)], factorUsed: 0.8, defaults)
        XCTAssertEqual(exp(PortionLearning.samples(defaults)[0]), 0.8, accuracy: 0.001)
    }

    func testPiecesExtrasAndOutliersAreLeftAlone() {
        let eggs = item("Eggs", 100, count: 2)
        let oil = item("Cooking oil", 8, inferred: true)
        let adjusted = PortionLearning.adjust([eggs, oil, item("Rice", 200)], by: 0.8)
        XCTAssertEqual(adjusted.map(\.grams), [100, 8, 160])
        XCTAssertEqual(adjusted[2].kcal, 320, accuracy: 0.01, "macros follow the weight")
        // Half a plate eaten (a tenth of the estimate) isn't a correction of the estimate.
        PortionLearning.record([(eggs, 50), (oil, 4), (item("Rice", 200), 15)], factorUsed: 1, defaults)
        XCTAssertTrue(PortionLearning.samples(defaults).isEmpty)
    }

    func testKeepsOnlyRecentFoods() {
        PortionLearning.record((0..<50).map { (item("F\($0)", 100), 100.0) }, factorUsed: 1, defaults)
        XCTAssertEqual(PortionLearning.samples(defaults).count, PortionLearning.keptSamples)
    }
}

/// Foods weighed on a scale: counted as the truth, and kept to show real accuracy.
final class WeighedPortionTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: "WeighedPortionTests")
        defaults.removePersistentDomain(forName: "WeighedPortionTests")
    }

    private func item(_ name: String, _ grams: Double) -> PhotoMeal.Item {
        PhotoMeal.Item(name: name, usdaQuery: name, grams: grams, raw: false, kcal: grams, protein: 0, carbs: 0, fat: 0)
    }

    func testTwoWeighedFoodsCountAsMuchAsSixEdits() {
        PortionLearning.record([(item("Rice", 200), 140), (item("Chicken", 100), 70)], factorUsed: 1, weighed: true, defaults)
        XCTAssertTrue(PortionLearning.samples(defaults).isEmpty, "kept apart from edits")
        XCTAssertEqual(PortionLearning.factor(defaults), exp(log(0.7) * 6 / 16), accuracy: 0.001)
    }

    func testWeighedFoodsOutweighEdits() {
        // Six edits say "as estimated"; four weighed foods (worth twelve) say 80%.
        XCTAssertLessThan(PortionLearning.factor(samples: Array(repeating: 0, count: 6),
                                                 weighed: Array(repeating: log(0.8), count: 4)), 0.9)
    }

    func testAccuracyComparesTheAIAndTheAppWithTheScale() {
        let shown = item("Rice", 200).resized(to: 150)   // the AI said 200 g; learning showed 150 g
        PortionLearning.record([(shown, 140), (item("Beans", 100), 110)], factorUsed: 1, weighed: true, defaults)
        let a = PortionLearning.accuracy(defaults)
        XCTAssertEqual(a?.foods, 2)
        XCTAssertEqual(a?.ai ?? 0, (60.0 / 140 + 10.0 / 110) / 2, accuracy: 0.001)
        XCTAssertEqual(a?.app ?? 0, (10.0 / 140 + 10.0 / 110) / 2, accuracy: 0.001)
        PortionLearning.reset(defaults)
        XCTAssertNil(PortionLearning.accuracy(defaults))
    }
}
