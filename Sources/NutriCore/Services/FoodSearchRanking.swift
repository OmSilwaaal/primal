import Foundation

/// Orders food search results so the plain food someone means comes first.
///
/// USDA's search ranks by text match alone, so "eggs" is swamped by packaged products all called "EGGS". Here the
/// plain reference foods (Foundation, SR Legacy, Survey and Avalon's own) are scored on how closely their name
/// matches, how simple it is and what kind of record it is; brands are kept apart, de-duplicated and shown after
/// them unless the search names the brand. Pure functions, tested in `SearchRankingTests`.
enum FoodSearchRanking {
    /// Everyday names that USDA files under another word. Only names checked against FoodData Central are here.
    static let synonyms: [(phrase: String, usda: String)] = [
        ("sea moss", "irishmoss"),
        ("irish moss", "irishmoss"),
        ("bone broth", "stock"),
        ("sweetbreads", "thymus"),
        ("sweetbread", "thymus"),
        ("a2 milk", "milk whole"),
        // USDA's raw farm milk is "Milk, producer, fluid, 3.7% milkfat".
        ("raw milk", "milk producer fluid"),
    ]

    /// Words in a name that mean a processed or unusual version. They count against a result unless searched for.
    static let noiseWords: Set<String> = [
        "substitute", "imitation", "babyfood", "baby", "infant", "formula", "toddler", "powder", "dehydrated",
        "flavored", "mix", "candy", "snack", "restaurant", "fast", "frozen", "canned", "sandwich", "pizza",
        "casserole", "dessert", "liquid", "lowfat", "nonfat", "reduced", "replacement", "glazed", "sweetened", "sugared", "salted",
    ]

    private static let stopWords: Set<String> = ["a", "an", "and", "of", "the", "with", "in", "or", "for"]

    /// The query USDA is sent: trimmed, lowercased, with known everyday names swapped for USDA's.
    static func usdaQuery(for query: String) -> String {
        var q = " " + query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) + " "
        for (phrase, usda) in synonyms where q.contains(" \(phrase) ") {
            q = q.replacingOccurrences(of: " \(phrase) ", with: " \(usda) ")
        }
        return q.trimmingCharacters(in: .whitespaces)
    }

    /// Lowercased words, letters and digits only ("Egg, whole, raw" → egg, whole, raw).
    static func words(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "%") })
            .map(String.init)
    }

    /// The query's meaningful words.
    static func tokens(_ query: String) -> [String] {
        words(query).filter { !stopWords.contains($0) }
    }

    /// "eggs" → "egg", "berries" → "berry", "tomatoes" → "tomato"; leaves "grass", "hummus" alone.
    static func singular(_ word: String) -> String {
        guard word.count > 3 else { return word }
        if word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        if word.hasSuffix("oes") { return String(word.dropLast(2)) }
        if word.hasSuffix("ss") || word.hasSuffix("us") || word.hasSuffix("is") { return word }
        if word.hasSuffix("s") { return String(word.dropLast()) }
        return word
    }

    /// One query word against one name word: the same word, its plural, or the start of a longer word ("chick" →
    /// "chicken"), so results appear while someone is still typing.
    static func matches(_ q: String, _ w: String) -> Bool {
        if w == q || singular(w) == singular(q) { return true }
        return q.count >= 3 && w.hasPrefix(q)
    }

    /// Whether every query word is somewhere in the text.
    static func matchesAll(_ text: String, tokens: [String]) -> Bool {
        let ws = words(text)
        return !tokens.isEmpty && tokens.allSatisfy { q in ws.contains { matches(q, $0) } }
    }

    /// Higher is better. Roughly: does every word match (100), how much of the name's first part is the query (up to
    /// 80), the record's kind (reference foods up, brands down), minus clutter (extra words, commas, processed
    /// versions nobody asked for). A brand the person typed lifts its products right back up.
    static func score(_ food: FoodSearchResult, tokens: [String]) -> Double {
        guard !tokens.isEmpty else { return 0 }
        let desc = food.description.lowercased()
        let all = words(desc)
        let head = words(String(desc.split(separator: ",").first ?? Substring(desc)))
        let matched = tokens.filter { q in all.contains { matches(q, $0) } }.count
        let share = Double(matched) / Double(tokens.count)
        var s: Double = matched == tokens.count ? 100 : 60 * share

        let inHead = tokens.filter { q in head.contains { matches(q, $0) } }.count
        s += 30 * Double(inHead) / Double(tokens.count)
        if head.map(singular) == tokens.map(singular) {
            s += 50          // the name is exactly what was searched: "Egg" for "eggs"
        } else if head.count <= tokens.count + 1, inHead == tokens.count {
            s += 20
        }

        s -= 3 * Double(desc.filter { $0 == "," }.count)
        s -= 1.5 * Double(max(0, all.count - tokens.count))
        let searched = Set(tokens.map(singular))
        for w in Set(all) where noiseWords.contains(w) && !searched.contains(singular(w)) { s -= 10 }
        if all.contains("raw") || all.contains("fresh") { s += 6 }
        if all.contains("whole") { s += 5 }   // the whole food before its parts: whole egg before white or yolk

        switch food.dataType {
        case AvalonFoods.dataType: s += 14
        case "Foundation": s += 12
        case "SR Legacy": s += 10
        case "Survey (FNDDS)": s -= 6      // mostly mixed dishes ("Egg, Benedict"): below the plain records
        case "Branded": s -= 30
        default: break
        }
        if brandMatch(food, tokens) { s += 45 }
        return s
    }

    struct Ranked {
        /// Plain foods: USDA's reference records and Avalon's own, best first.
        var foods: [FoodSearchResult]
        /// Packaged products, best first, one row per distinct name.
        var brands: [FoodSearchResult]
        /// True when the search names a brand, so brands go above plain foods.
        var brandsFirst: Bool
    }

    /// Splits, filters, de-duplicates and orders. Results that don't contain every query word are dropped when
    /// enough do.
    static func rank(query: String, generic: [FoodSearchResult], branded: [FoodSearchResult],
                     extras: [FoodSearchResult] = []) -> Ranked {
        let t = tokens(query)
        let usdaTokens = tokens(usdaQuery(for: query))
        func best(_ list: [FoodSearchResult], tokens t: [String]) -> [(FoodSearchResult, Double)] {
            var scored = list.map { ($0, score($0, tokens: t)) }
            let full = scored.filter { matchesAll($0.0.description, tokens: t) || brandMatch($0.0, t) }
            if full.count >= 3 { scored = full }
            return scored.sorted { $0.1 > $1.1 }
        }

        // Avalon's foods are matched on the words typed; USDA's on the words it was sent (a synonym may differ).
        var seenFoods = Set<String>()
        let foods = (best(extras, tokens: t).filter { matchesAll($0.0.description, tokens: t) }
                     + best(generic, tokens: usdaTokens))
            .sorted { $0.1 > $1.1 }
            .map(\.0)
            .filter { seenFoods.insert(key($0)).inserted }

        // Brands must name every word searched (in the product or the brand): USDA also matches ingredient lists,
        // which is how "eggs" brought up cake mixes.
        var seenBrands = Set<String>()
        let rankedBrands = best(branded, tokens: t).filter { food, _ in
            let w = words(food.description) + words(food.brandOwner ?? "")
            return t.allSatisfy { q in w.contains { matches(q, $0) } }
        }
        let brands = rankedBrands.map(\.0).filter { seenBrands.insert(key($0)).inserted }

        let topBrand = rankedBrands.first.map { brandMatch($0.0, t) } ?? false
        return Ranked(foods: foods, brands: brands, brandsFirst: topBrand)
    }

    /// The same name (and, for a product, the same brand) is the same food: the best-scored copy is kept.
    private static func key(_ food: FoodSearchResult) -> String {
        "\(words(food.description).joined(separator: " "))|\(food.brandOwner.map(words)?.joined(separator: " ") ?? "")"
    }

    /// The search names this product's brand: a word typed is in the brand but not the product's name ("vital" in
    /// "vital farms eggs"; not "egg" for Oakdell Egg Farms' eggs).
    private static func brandMatch(_ food: FoodSearchResult, _ tokens: [String]) -> Bool {
        guard food.dataType == "Branded", let brand = food.brandOwner else { return false }
        let bw = words(brand)
        let dw = words(food.description)
        return tokens.contains { q in bw.contains { matches(q, $0) } && !dw.contains { matches(q, $0) } }
    }
}

// MARK: - Foods you've logged

extension FoodSearchResult {
    /// The data type for a food rebuilt from your own log.
    static let loggedDataType = "Your foods"

    /// A food you've logged before, rebuilt per 100 g from the meal so it logs again exactly as it did, starting
    /// at the portion you had last time.
    static func fromLogged(_ meal: MealEntry) -> FoodSearchResult {
        let k = meal.servingSize > 0 ? 100 / meal.servingSize : 0
        let pairs: [(Int, Double)] = [
            (1008, meal.calories), (1003, meal.protein), (1005, meal.carbohydrates), (1004, meal.totalFat),
            (1079, meal.fiber), (2000, meal.sugar), (1258, meal.saturatedFat), (1253, meal.cholesterol),
            (1093, meal.sodium), (1051, meal.water), (1106, meal.vitaminA), (1162, meal.vitaminC),
            (1114, meal.vitaminD), (1109, meal.vitaminE), (1185, meal.vitaminK), (1165, meal.thiamin),
            (1166, meal.riboflavin), (1167, meal.niacin), (1175, meal.vitaminB6), (1177, meal.folate),
            (1178, meal.vitaminB12), (1087, meal.calcium), (1089, meal.iron), (1090, meal.magnesium),
            (1091, meal.phosphorus), (1092, meal.potassium), (1095, meal.zinc), (1103, meal.selenium),
            (1098, meal.copper), (1101, meal.manganese), (1180, meal.choline), (1100, meal.iodine),
            (1183, meal.vitaminK2), (1404, meal.omega3), (1316, meal.omega6),
        ]
        var food = FoodSearchResult(
            fdcId: meal.fdcId, description: meal.foodName, dataType: loggedDataType, brandOwner: nil,
            servingSize: meal.servingSize.rounded(), servingSizeUnit: "g",
            foodNutrients: pairs.filter { $0.1 > 0 }.map { FoodNutrientItem(nutrientId: $0.0, value: $0.1 * k) })
        food.loggedSource = meal.source
        food.loggedUnit = meal.unit.isGram ? nil : meal.unit
        return food
    }

    /// Your logged foods, newest first, one per name, optionally only those matching a search.
    static func logged(from meals: [MealEntry], matching query: String = "", limit: Int) -> [FoodSearchResult] {
        let t = FoodSearchRanking.tokens(query)
        var seen = Set<String>()
        var out: [FoodSearchResult] = []
        for meal in meals.sorted(by: { $0.date > $1.date }) where meal.servingSize > 0 && meal.calories >= 0 {
            let name = meal.foodName.lowercased()
            guard seen.insert(name).inserted else { continue }
            if !t.isEmpty, !FoodSearchRanking.matchesAll(meal.foodName, tokens: t) { continue }
            out.append(.fromLogged(meal))
            if out.count == limit { break }
        }
        return out
    }
}
