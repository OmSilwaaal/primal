import XCTest
@testable import NutriCore

/// Scores photo-scan eval results (from the scratch eval harness) the way the app would show them: each plate's
/// foods matched to USDA on the phone (`PhotoMeal.resolve`), so the logged calories can be compared with the model's
/// own. Skipped unless TEST_RUNNER_EVAL_FILE names a results file; writes `<file>.usda.json` beside it.
final class PhotoEvalTests: XCTestCase {
    private struct Results: Decodable { let out: [Plate] }
    private struct Plate: Decodable {
        let id: String
        let truthKcal: Double?
        let raw: [Raw]?
    }
    private struct Raw: Decodable {
        let name: String
        let usdaQuery: String
        let grams: Double
        let raw: Bool
        let kcal: Double
        let protein: Double
        let carbs: Double
        let fat: Double
        let inferred: Bool?
    }
    private struct Scored: Encodable {
        let id: String
        let truthKcal: Double
        let modelKcal: Double
        let appKcal: Double
        let matched: Int
        let items: Int
        let parts: [String]
    }

    func testScoreEvalWithUSDA() async throws {
        guard let path = ProcessInfo.processInfo.environment["EVAL_FILE"], !path.isEmpty else {
            throw XCTSkip("set TEST_RUNNER_EVAL_FILE to an eval results file")
        }
        let results = try JSONDecoder().decode(Results.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        var scored: [Scored] = []
        for plate in results.out {
            guard let truth = plate.truthKcal, let raw = plate.raw, !raw.isEmpty else { continue }
            let items = raw.map {
                PhotoMeal.Item(name: $0.name, usdaQuery: $0.usdaQuery, grams: $0.grams, raw: $0.raw, kcal: $0.kcal,
                               protein: $0.protein, carbs: $0.carbs, fat: $0.fat, inferred: $0.inferred)
            }
            let result = await PhotoMeal.resolve(items)
            let app = MealEntry(from: result.food, servingSize: result.grams).calories
            scored.append(Scored(
                id: plate.id, truthKcal: truth, modelKcal: items.reduce(0) { $0 + $1.kcal }, appKcal: app,
                matched: result.matched, items: items.count,
                parts: result.parts.map { p in
                    let k = p.match.map { Int($0.energyKcal * p.item.grams / 100) } ?? Int(p.item.kcal)
                    return "\(p.item.name) \(Int(p.item.grams))g model \(Int(p.item.kcal)) app \(k) ← \(p.match?.description ?? "no match")"
                }))
        }
        let out = URL(fileURLWithPath: path + ".usda.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        try encoder.encode(scored).write(to: out)
        let mape = { (k: KeyPath<Scored, Double>) in
            scored.map { abs($0[keyPath: k] - $0.truthKcal) / $0.truthKcal }.reduce(0, +) / Double(scored.count) * 100
        }
        let matched = scored.reduce(0) { $0 + $1.matched }, total = scored.reduce(0) { $0 + $1.items }
        print("EVAL USDA: \(scored.count) plates · model kcal error \(Int(mape(\.modelKcal)))% · app kcal error \(Int(mape(\.appKcal)))% · matched \(matched)/\(total) foods")
    }
}
