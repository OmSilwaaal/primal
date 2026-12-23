import Foundation

/// Turns a photo's AI reading into a meal with real nutrition data.
///
/// The model (Claude Sonnet 5.5, on the server) is good at *what* and *how much* (it names each food on the plate and estimates its weight) and poor at
/// micronutrients, so it only does that part. Each food is then looked up in USDA (Foundation / SR Legacy, then
/// FNDDS for mixed dishes; carried in the app, see `LocalUSDA`) for its full per-100 g profile — vitamins, minerals, omega-3 and all. A match is only used
/// when its name agrees with the food, it has energy, and its kcal is within reason of the model's own estimate;
/// otherwise that food keeps the model's macros. The parts are combined into one per-100 g food, so the scan card's
/// serving control and logging work exactly as for search and barcode.
enum PhotoMeal {
    /// `FoodSearchResult.dataType` for a photo meal (shown as the meal's source).
    static let dataType = "Photo estimate"

    /// One food the model saw.
    struct Item: Codable, Equatable {
        var name: String
        /// A USDA-style description to search for, e.g. "Beef, ribeye, steak, raw".
        var usdaQuery: String
        var grams: Double
        var raw: Bool
        // The model's own estimate for this portion, used to sanity-check the USDA match and as the fallback.
        var kcal: Double
        var protein: Double
        var carbs: Double
        var fat: Double
        /// How many pieces the model counted (3 bananas, 0.5 of one); nil or 0 when it isn't eaten in pieces.
        var count: Double? = nil
        /// One piece, singular and plural: "banana" / "bananas".
        var unit: String? = nil
        var unitPlural: String? = nil
        /// The dish this is part of ("Chicken burrito bowl"); empty or nil for a food on its own.
        var dish: String? = nil
        /// "high" | "medium" | "low": how sure the model is of the food and its amount.
        var confidence: String? = nil
        /// Likely there but not clearly seen (cooking oil, dressing, butter in a sandwich).
        var inferred: Bool? = nil

        /// The AI's own weight before the app adjusted it to this person (`PortionLearning`, `MealMemory`); nil when
        /// unadjusted. Never sent by the server.
        var estimatedGrams: Double? = nil

        /// The same food at another weight, its macros scaled to match, remembering the AI's original estimate.
        func resized(to newGrams: Double) -> Item {
            guard grams > 0, newGrams != grams else { return self }
            var r = self
            let k = newGrams / grams
            r.estimatedGrams = estimatedGrams ?? grams
            r.grams = newGrams
            r.kcal *= k; r.protein *= k; r.carbs *= k; r.fat *= k
            return r
        }

        var isInferred: Bool { inferred == true }
        var isUnsure: Bool { confidence == "low" }
        var dishName: String { dish?.trimmingCharacters(in: .whitespaces) ?? "" }

        /// The model's piece as a unit (one banana = total grams ÷ 3), so the scan card can step whole bananas.
        var servingUnit: ServingUnit? {
            guard let count, count > 0, let unit, !unit.isEmpty, grams > 0 else { return nil }
            return ServingUnit(name: unit, plural: unitPlural.flatMap { $0.isEmpty ? nil : $0 } ?? ServingUnit.pluralize(unit),
                               grams: grams / count)
        }
    }

    /// One food on the plate, with its own per-100 g profile, so it can be resized and logged on its own.
    struct Part {
        let item: Item
        let match: FoodSearchResult?
        /// Per 100 g of this food alone: the USDA match, or the model's macros when there's no trustworthy match.
        let food: FoodSearchResult
    }

    /// What the scan card shows and logs.
    struct Result {
        let food: FoodSearchResult      // per 100 g of the whole plate
        let grams: Double               // the plate's total weight
        let items: [Item]
        /// How many items got their nutrients from USDA (the rest use the model's macros only).
        let matched: Int
        /// Each food separately (the scan card lets each be resized, and logs each as its own meal entry).
        var parts: [Part] = []
        /// The model's name for the whole photo ("Chicken burrito bowl"); empty when it gave none.
        var mealName: String = ""
        /// "meal" | "packaged" | "screen_or_print": a photo of a screen or print gets typical-serving amounts.
        var photoKind: String = "meal"
        /// The scale `PortionLearning` applied to the AI's weights (1 when none), so logging can learn from the
        /// AI's own estimate rather than the scaled one.
        var portionFactor: Double = 1
        /// The remembered meal whose portions this scan started from (`MealMemory`), if any.
        var rememberedMeal: String? = nil
    }

    /// Whether a photo shows someone's own served portion, which is what portion learning is about.
    static func isServed(_ photoKind: String) -> Bool { photoKind == "meal" }

    // The prompt and the model call live on the server (supabase/functions/ai, SCAN_SYSTEM): the app never
    // talks to a model directly.

    // MARK: Parsing

    /// The model's text as items. Tolerates code fences and drops items without a name or weight.
    static func parse(_ text: String) throws -> [Item] {
        let cleaned = text
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        struct Reply: Decodable { let items: [Item] }
        let reply = try JSONDecoder().decode(Reply.self, from: Data(cleaned.utf8))
        return reply.items.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty && $0.grams > 0 }
    }

    // MARK: Matching

    /// A name as matching words: lowercased, plurals cut ("eggs" → "egg", and "potatoes" / "potato" or "berries" /
    /// "berry" the same), filler words dropped.
    static func words(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "%") })
            .map { w in
                let one = w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") ? w.dropLast() : w
                guard one.count > 4 else { return String(one) }
                return one.hasSuffix("ie") ? one.dropLast(2) + "y" : one.hasSuffix("oe") ? String(one.dropLast()) : String(one)
            }
            .filter { !["and", "with", "the", "of", "a"].contains($0) }
    }

    /// The words between a USDA-style name's first and second commas that aren't already in the first part: which
    /// kind of the food it is ("Salad dressing, ranch dressing" → ranch).
    private static func variety(_ name: String) -> Set<String> {
        let segments = name.split(separator: ",")
        guard segments.count > 1 else { return [] }
        return Set(words(String(segments[1]))).subtracting(words(String(segments[0]))).subtracting(softWords)
    }

    /// Words that say little about which food it is: they count for less when names are compared.
    private static let softWords: Set<String> = ["raw", "cooked", "fresh", "plain", "regular", "commercial", "commercially",
                                                 "prepared", "variety", "all", "shredded", "sliced", "chopped", "diced"]
    /// Not what's on a plate, unless the AI says so.
    private static let unmade: Set<String> = ["mix", "dough", "dry", "powder", "dehydrated", "imitation", "substitute", "unprepared"]
    /// Parts of an animal with nutrition of their own: one named on either side must be on both, or bone marrow is
    /// logged as rib meat and blood as mince.
    private static let parts: Set<String> = ["blood", "marrow", "liver", "heart", "kidney", "tongue", "tripe", "brain", "spleen",
                                             "pancrea", "thymu", "thymus", "pancreas", "lung", "tallow", "suet", "lard", "yolk"]
    private static let animals: Set<String> = ["beef", "veal", "lamb", "pork", "chicken", "turkey", "duck", "goose", "bison", "deer", "game", "egg"]

    /// The best USDA candidate for an item, or nil when none is trustworthy.
    static func bestMatch(for item: Item, in candidates: [FoodSearchResult]) -> FoodSearchResult? {
        let text = item.usdaQuery.isEmpty ? item.name : item.usdaQuery
        let ordered = words(text)
        let query = Set(ordered)
        guard let kind = ordered.first else { return nil }
        // The part after the first comma says which one ("Salad dressing, vinaigrette"). When the record names a
        // different one ("Salad dressing, mayonnaise") and neither appears in the other, it's a different food,
        // however many other words they share. ("Oil, canola" still matches "Oil, vegetable, canola".)
        let variety = Self.variety(text)
        let weight = { (words: Set<String>) in words.reduce(0.0) { $0 + (softWords.contains($1) ? 0.4 : 1) } }
        let asked = weight(query)
        let forBabies = query.contains("babyfood") || query.contains("baby") || query.contains("infant")
        var best: (food: FoodSearchResult, score: Double)?
        for (rank, food) in candidates.enumerated() {
            let description = Set(words(food.description))
            let hit = weight(query.intersection(description)) / asked
            // USDA names lead with the kind of food ("Mollusks, oyster…", "Beef, liver…"): it must be there, so
            // "Mushrooms, oyster, raw" can't stand in for oysters.
            guard hit >= 0.6, description.contains(kind) else { continue }
            if animals.contains(kind), query.intersection(parts) != description.intersection(parts) { continue }
            let named = Self.variety(food.description)
            if !variety.isEmpty, !named.isEmpty, variety.isDisjoint(with: description), named.isDisjoint(with: query) { continue }
            // "Babyfood, vegetable and brown rice" isn't a rice pilaf.
            if !forBabies, description.contains("babyfood") || description.contains("infant") || description.contains("toddler") { continue }
            // Energy must be there (unless the model sees a zero-calorie item), and close to the model's estimate:
            // a 2.5× gap means the search found the wrong thing (oyster mushrooms for oysters).
            let kcal = food.energyKcal * item.grams / 100
            if food.energyKcal <= 0 && item.kcal > 5 { continue }
            if item.kcal > 20, kcal > 0, max(kcal, item.kcal) / min(kcal, item.kcal) > 2.5 { continue }
            let rawAgrees = description.contains("raw") == item.raw
            let extra = Double(description.subtracting(query).count)
            let completeness: Double = Double(min(food.nutrientCount, 100)) / 50   // SR Legacy ~100 nutrients → 2
            let rawBonus: Double = rawAgrees ? 1.5 : -1.5
            let tieBreak: Double = Double(rank) * 0.1                              // USDA's own ranking
            var score: Double = hit * 10
            score -= extra * 0.25
            score += completeness + rawBonus - tieBreak
            // Between records that fit, the one nearer the energy the model saw, and led by the same word
            // ("Bagels, plain" before "Snacks, bagel chips, plain").
            if item.kcal > 20, kcal > 0 { score -= 4 * abs(log(kcal / item.kcal)) }
            if words(food.description).first == kind { score += 1 }
            score -= 1.5 * Double(description.intersection(unmade).subtracting(query).count)
            if best == nil || score > best!.score { best = (food, score) }
        }
        return best?.food
    }

    // MARK: Combining

    /// The plate as one food per 100 g: each nutrient is the weight-weighted sum of its parts. Items without a USDA
    /// match contribute the model's kcal and macros.
    static func combine(_ parts: [(item: Item, match: FoodSearchResult?)]) -> FoodSearchResult {
        let total = parts.reduce(0) { $0 + $1.item.grams }
        var sums: [Int: Double] = [:]
        for (item, match) in parts {
            if let match {
                let f = item.grams / 100
                for n in match.foodNutrients where n.value > 0 && n.nutrientId != 2047 && n.nutrientId != 2048 {
                    sums[n.nutrientId, default: 0] += n.value * f
                }
                // Energy under 1008 whatever ID the record used.
                if match.nutrient(1008) <= 0 { sums[1008, default: 0] += match.energyKcal * f }
            } else {
                sums[1008, default: 0] += item.kcal
                sums[1003, default: 0] += item.protein
                sums[1005, default: 0] += item.carbs
                sums[1004, default: 0] += item.fat
            }
        }
        let scale = total > 0 ? 100 / total : 0
        let nutrients = sums.map { FoodNutrientItem(nutrientId: $0.key, value: $0.value * scale) }
            .sorted { $0.nutrientId < $1.nutrientId }
        return FoodSearchResult(fdcId: 0, description: name(for: parts.map(\.item)), dataType: dataType,
                                servingSize: total, servingSizeUnit: "g", foodNutrients: nutrients)
    }

    /// "Ribeye steak + egg yolks", with ", raw" when everything on the plate is uncooked, as USDA names describe it.
    static func name(for items: [Item]) -> String {
        guard let first = items.first else { return "Meal" }
        let names = ([first.name] + items.dropFirst().map { $0.name.lowercased() }).joined(separator: " + ")
        return items.allSatisfy(\.raw) && !names.lowercased().contains("raw") ? names + ", raw" : names
    }

    #if DEBUG
    /// Screenshots: a burrito bowl as the model would describe it (no USDA lookup).
    static func debugBowl() -> Result {
        func item(_ name: String, _ g: Double, _ kcal: Double, _ p: Double, _ c: Double, _ f: Double,
                  inferred: Bool = false, confidence: String = "high", dish: String = "Chicken burrito bowl") -> Item {
            Item(name: name, usdaQuery: name, grams: g, raw: false, kcal: kcal, protein: p, carbs: c, fat: f,
                 dish: dish, confidence: confidence, inferred: inferred)
        }
        let items = [
            item("Cilantro-lime rice", 180, 230, 4, 48, 2), item("Cooking oil", 7, 62, 0, 0, 7, inferred: true),
            item("Grilled chicken", 120, 200, 37, 0, 5),
            item("Black beans", 90, 120, 8, 21, 0.5), item("Guacamole", 60, 95, 1, 5, 9),
            item("Pico de gallo", 50, 10, 0.5, 2, 0), item("Shredded cheese", 25, 100, 6, 1, 8, confidence: "low"),
            item("Iced coffee", 350, 20, 1, 3, 0.5, dish: ""),
        ]
        let parts = items.map { Part(item: $0, match: nil, food: combine([($0, nil)])) }
        return Result(food: combine(items.map { ($0, nil) }), grams: items.reduce(0) { $0 + $1.grams }, items: items,
                      matched: 0, parts: parts, mealName: "Chicken burrito bowl", photoKind: "meal")
    }
    #endif

    // MARK: Lookup

    /// The USDA match for one item from the foods carried in the app: Foundation / SR Legacy first, then FNDDS for
    /// mixed and cooked dishes ("beef stew"), as the network search did.
    static func localMatch(for item: Item, in usda: LocalUSDA) -> FoodSearchResult? {
        let query = item.usdaQuery.isEmpty ? item.name : item.usdaQuery
        if let match = bestMatch(for: item, in: usda.search(query, kinds: [.foundation, .srLegacy])) { return match }
        if let match = bestMatch(for: item, in: usda.search(query, kinds: [.survey])) { return match }
        // "Oatmeal, cooked": every cooked food outranks oatmeal in the search. Again with only the words that matter.
        let plain = words(query).filter { !softWords.contains($0) }.joined(separator: " ")
        if !plain.isEmpty, let match = bestMatch(for: item, in: usda.search(plain, kinds: [.foundation, .srLegacy, .survey], limit: 25)) { return match }
        // What USDA has no plain record of (beef marrow, camel milk).
        return bestMatch(for: item, in: AvalonFoods.all)
    }

    /// Looks every item up in USDA and combines them: on the phone when the foods file loaded (milliseconds),
    /// otherwise over the network (in parallel).
    static func resolve(_ items: [Item], mealName: String = "", photoKind: String = "meal",
                        usda: LocalUSDA? = LocalUSDA.shared) async -> Result {
        if let usda {
            return result(items, matches: items.map { localMatch(for: $0, in: usda) }, mealName: mealName, photoKind: photoKind)
        }
        let matches = await withTaskGroup(of: (Int, FoodSearchResult?).self) { group in
            for (i, item) in items.enumerated() {
                group.addTask {
                    let query = item.usdaQuery.isEmpty ? item.name : item.usdaQuery
                    if let whole = try? await USDAService.fetch(query: query, dataTypes: ["Foundation", "SR Legacy"], pageSize: 10),
                       let match = bestMatch(for: item, in: whole) {
                        return (i, match)
                    }
                    // Mixed and cooked dishes ("beef stew") live in FNDDS.
                    let dishes = (try? await USDAService.fetch(query: query, dataTypes: ["Survey (FNDDS)"], pageSize: 10)) ?? []
                    return (i, bestMatch(for: item, in: dishes))
                }
            }
            var found = [FoodSearchResult?](repeating: nil, count: items.count)
            for await (i, match) in group { found[i] = match }
            return found
        }
        return result(items, matches: matches, mealName: mealName, photoKind: photoKind)
    }

    private static func result(_ items: [Item], matches: [FoodSearchResult?], mealName: String, photoKind: String) -> Result {
        let parts = Array(zip(items, matches)).map { (item: $0.0, match: $0.1) }
        return Result(food: combine(parts), grams: items.reduce(0) { $0 + $1.grams }, items: items,
                      matched: matches.compactMap { $0 }.count,
                      parts: parts.map { Part(item: $0.item, match: $0.match, food: combine([$0])) },
                      mealName: mealName, photoKind: photoKind)
    }
}
