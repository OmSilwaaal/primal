import Foundation

/// Foods kept to hand: favourites, and ones the person made themselves (a family recipe, a label with no barcode).
struct SavedFood: Codable, Identifiable, Equatable {
    static let ownSource = "Your food"

    var id = UUID()
    var name: String
    var fdcId = 0
    var source: String
    /// Nutrients per 100 g, by USDA nutrient id (as `FoodSearchResult` keeps them).
    var per100g: [Int: Double]
    var grams: Double
    var unit: ServingUnit

    var isOwn: Bool { source == Self.ownSource }
    var kcal: Double { (per100g[1008] ?? 0) * grams / 100 }

    init(from food: FoodSearchResult) {
        name = food.description
        fdcId = food.fdcId
        source = food.loggedSource ?? (food.dataType == "Open Food Facts" ? "Open Food Facts" : food.dataType == AvalonFoods.dataType ? "Avalon reference" : "USDA")
        per100g = Dictionary(food.foodNutrients.map { ($0.nutrientId, $0.value) }, uniquingKeysWith: { a, _ in a })
        if per100g[1008] == nil { per100g[1008] = food.energyKcal }
        grams = food.defaultServingGrams
        unit = food.loggedUnit ?? food.householdUnit ?? .gram
    }

    /// One the person made: the numbers are for one serving, as a label gives them.
    init(name: String, servingGrams: Double, kcal: Double, protein: Double, carbs: Double, fat: Double, fiber: Double) {
        self.name = name
        source = Self.ownSource
        grams = servingGrams
        unit = ServingUnit(name: "serving", plural: "servings", grams: servingGrams)
        let k = servingGrams > 0 ? 100 / servingGrams : 0
        per100g = [1008: kcal * k, 1003: protein * k, 1005: carbs * k, 1004: fat * k, 1079: fiber * k].filter { $0.value > 0 }
    }

    /// The food again, ready to log, opening on the saved portion.
    var food: FoodSearchResult {
        var f = FoodSearchResult(fdcId: fdcId, description: name, dataType: FoodSearchResult.loggedDataType,
                                 servingSize: grams, servingSizeUnit: "g",
                                 foodNutrients: per100g.sorted { $0.key < $1.key }.map { FoodNutrientItem(nutrientId: $0.key, value: $0.value) })
        f.loggedSource = source
        f.loggedUnit = unit.isGram ? nil : unit
        return f
    }
}

@MainActor
final class FoodShelf: ObservableObject {
    static let shared = FoodShelf()
    static let storageKey = "foodShelf.v1"

    @Published private(set) var foods: [SavedFood] = []

    init() { reload() }

    /// Read again when a different person's settings come in (see `LocalStore`).
    func reload() {
        foods = UserDefaults.standard.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode([SavedFood].self, from: $0) } ?? []
    }

    var favourites: [SavedFood] { foods.filter { !$0.isOwn } }
    var own: [SavedFood] { foods.filter(\.isOwn) }

    func has(_ name: String) -> Bool { foods.contains { $0.name.lowercased() == name.lowercased() } }

    /// Newest first; one per name, so saving again updates it.
    func add(_ food: SavedFood) {
        foods.removeAll { $0.name.lowercased() == food.name.lowercased() }
        foods.insert(food, at: 0)
        save()
    }

    func remove(named name: String) {
        foods.removeAll { $0.name.lowercased() == name.lowercased() }
        save()
    }

    /// Keeps or lets go of a food; true when it's now kept.
    @discardableResult func toggle(_ food: FoodSearchResult) -> Bool {
        // A food they made is only deleted in My foods, where the button says so: the star would lose their numbers.
        if own.contains(where: { $0.name.lowercased() == food.description.lowercased() }) { return true }
        if has(food.description) { remove(named: food.description); return false }
        add(SavedFood(from: food)); return true
    }

    func matching(_ query: String) -> [FoodSearchResult] {
        let t = FoodSearchRanking.tokens(query)
        return foods.filter { t.isEmpty || FoodSearchRanking.matchesAll($0.name, tokens: t) }.map(\.food)
    }

    /// Kept foods first, then the log's, one per name.
    func first(_ logged: [FoodSearchResult], matching query: String = "") -> [FoodSearchResult] {
        var seen = Set<String>()
        return (matching(query) + logged).filter { seen.insert($0.description.lowercased()).inserted }
    }

    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(foods), forKey: Self.storageKey) }
}
