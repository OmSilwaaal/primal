import Foundation

/// Foods people eat that USDA FoodData Central doesn't list as a plain food (checked against it in December 2026):
/// colostrum, camel milk, bee products, marrow, collagen, desiccated liver and similar. Values are per 100 g, typical
/// rather than exact, and each food says where its numbers come from. A packaged product's own label (scan its
/// barcode) is always more exact.
///
/// Searched on the device, so they appear instantly and work without an account. Ids are negative so they never
/// collide with USDA's and never ask USDA for portions.
enum AvalonFoods {
    static let dataType = "Avalon reference"

    private static func food(_ id: Int, _ name: String, kcal: Double, protein: Double, fat: Double, carbs: Double,
                             sugar: Double = 0, fiber: Double = 0, water: Double = 0, extra: [Int: Double] = [:],
                             serving: (grams: Double, words: String)? = nil, note: String) -> FoodSearchResult {
        var nutrients: [Int: Double] = [1008: kcal, 1003: protein, 1004: fat, 1005: carbs, 2000: sugar, 1079: fiber,
                                        1051: water]
        nutrients.merge(extra) { _, new in new }
        var f = FoodSearchResult(
            fdcId: id, description: name, dataType: dataType, brandOwner: nil,
            servingSize: serving?.grams, servingSizeUnit: serving == nil ? nil : "g",
            foodNutrients: nutrients.filter { $0.value > 0 }.sorted { $0.key < $1.key }
                .map { FoodNutrientItem(nutrientId: $0.key, value: $0.value) })
        f.householdServingFullText = serving?.words
        f.note = note
        return f
    }

    // USDA nutrient ids used below: 1087 calcium (mg), 1089 iron (mg), 1098 copper (mg), 1106 vitamin A (mcg RAE),
    // 1166 riboflavin (mg), 1178 vitamin B12 (mcg).
    static let all: [FoodSearchResult] = [
        // Ghee is listed by USDA as "Butter oil, anhydrous", a name nobody searches for.
        food(-1009, "Ghee (clarified butter)", kcal: 876, protein: 0.3, fat: 99.5, carbs: 0, water: 0.2,
             extra: [1106: 840], serving: (13, "1 tbsp"),
             note: "USDA SR Legacy \u{201C}Butter oil, anhydrous\u{201D}, which is ghee."),
        food(-1010, "Chlorella, dried powder", kcal: 410, protein: 58.4, fat: 9.3, carbs: 23.2, fiber: 0.3, water: 5,
             extra: [1089: 130], serving: (3, "1 tsp"),
             note: "Typical of Chlorella vulgaris powder labels. Products vary; a label is more exact."),
        food(-1001, "Colostrum, bovine, liquid (first milking)", kcal: 127, protein: 14.0, fat: 6.7, carbs: 2.7,
             sugar: 2.7, water: 74.4, extra: [1087: 260],
             note: "First-milking cow colostrum: 14% protein, 6.7% fat, 2.7% lactose (McGrath et al., 2016). Approximate."),
        food(-1002, "Colostrum powder, bovine, whole", kcal: 443, protein: 48.7, fat: 23.3, carbs: 9.4, sugar: 9.4,
             water: 4, serving: (10, "1 tbsp"),
             note: "First-milking colostrum dried to 4% moisture. Products vary (many are partly skimmed); a label is more exact."),
        food(-1003, "Camel milk, whole", kcal: 64, protein: 3.1, fat: 3.8, carbs: 4.4, sugar: 4.4, water: 87.6,
             serving: (244, "1 cup"),
             note: "Average of published camel milk analyses (Konuspayeva et al., 2009). Approximate."),
        food(-1004, "Bee pollen", kcal: 326, protein: 22.7, fat: 5.1, carbs: 55.0, sugar: 30.8, fiber: 7.7, water: 7,
             serving: (5, "1 tsp"),
             note: "Mid-range of bee pollen analyses (Campos et al., 2008); varies a lot with the flowers. Approximate."),
        food(-1005, "Royal jelly, fresh", kcal: 153, protein: 13.0, fat: 5.0, carbs: 14.0, sugar: 11.0, water: 66,
             serving: (5, "1 tsp"),
             note: "Typical fresh royal jelly, within the ISO 12824 ranges. Approximate."),
        food(-1006, "Bone marrow, beef, raw", kcal: 786, protein: 6.7, fat: 84.4, carbs: 0, water: 8,
             serving: (14, "1 tbsp"),
             note: "Raw beef marrow is almost all fat. USDA only lists caribou marrow. Approximate."),
        food(-1007, "Collagen peptides, powder", kcal: 350, protein: 90.0, fat: 0, carbs: 0, water: 7,
             serving: (10, "1 scoop"),
             note: "Typical unflavoured collagen peptides label. Approximate; use your product's label if it differs."),
        food(-1008, "Liver, beef, desiccated (freeze-dried)", kcal: 444, protein: 67.0, fat: 11.9, carbs: 12.8, water: 4,
             extra: [1106: 16_339, 1178: 195, 1089: 16.1, 1098: 32.1, 1166: 9.06],
             serving: (3, "1 tsp"),
             note: "USDA raw beef liver with its water removed (to 4%). Freeze-drying keeps most nutrients. Approximate."),
    ]

    /// Avalon's foods matching a search, best first.
    static func search(_ query: String) -> [FoodSearchResult] {
        let t = FoodSearchRanking.tokens(query)
        guard !t.isEmpty else { return [] }
        return all.filter { FoodSearchRanking.matchesAll($0.description, tokens: t) }
            .sorted { FoodSearchRanking.score($0, tokens: t) > FoodSearchRanking.score($1, tokens: t) }
    }
}
