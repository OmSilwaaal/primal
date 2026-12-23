import Foundation

/// Reads a meal someone typed out ("two scrambled eggs, a slice of sourdough with butter and a large latte") into
/// foods with amounts, each matched to a USDA record. All on the phone: instant, free, and nothing is sent anywhere.
///
/// The text is cut into phrases; each phrase gives an amount, a unit and a food. Foods come from what this person has
/// logged before when it's the very same name, then the everyday list (`TypedFood`), then the whole USDA file. Anything
/// it can't place is handed back, never guessed.
struct TypedMeal {
    struct Food: Identifiable {
        let id: Int
        /// As typed, for finding it again.
        let phrase: String
        let item: PhotoMeal.Item
        let match: FoodSearchResult
        var kcal: Double { match.energyKcal * item.grams / 100 }
        /// "2 eggs", "1 cup", "120 g".
        var amount: String {
            let unit = item.servingUnit ?? .gram
            return unit.describe(grams: item.grams)
        }
    }

    var foods: [Food] = []
    /// Phrases with no food it could place, as typed.
    var unknown: [String] = []
    var kcal: Double { foods.reduce(0) { $0 + $1.kcal } }

    /// For the review sheet: the same card a photo scan opens, each food adjustable.
    var result: PhotoMeal.Result {
        let parts = foods.map { PhotoMeal.Part(item: $0.item, match: $0.match, food: $0.match) }
        return PhotoMeal.Result(food: PhotoMeal.combine(foods.map { ($0.item, $0.match) }),
                                grams: foods.reduce(0) { $0 + $1.item.grams }, items: foods.map(\.item),
                                matched: foods.count, parts: parts)
    }

    // MARK: - Reading

    /// `logged`: this person's own foods (`FoodSearchResult.logged`), so "my usual smoothie bowl" by name is found.
    static func read(_ text: String, usda: LocalUSDA?, logged: [FoodSearchResult] = []) -> TypedMeal {
        var meal = TypedMeal()
        var previous: TypedFood?
        for (joiner, phrase) in phrases(text) {
            let p = parse(phrase)
            guard !p.food.isEmpty else { continue }
            if let (food, known) = resolve(p, after: joiner == "with" ? previous : nil, usda: usda, logged: logged) {
                // "Cream cheese bagel": two foods it knows and no record of them together. Both, not just the first.
                if let both = twoFoods(p, matched: food.match, usda: usda) {
                    for f in both { meal.foods.append(Food(id: meal.foods.count, phrase: phrase, item: f.item, match: f.match)) }
                    previous = nil
                    continue
                }
                meal.foods.append(Food(id: meal.foods.count, phrase: phrase, item: food.item, match: food.match))
                previous = known
            } else {
                meal.unknown.append(phrase)
                previous = nil
            }
        }
        return meal
    }

    /// Whether a search box holds several foods rather than one ("eggs and toast", "steak, rice, broccoli").
    static func soundsLikeAMeal(_ text: String) -> Bool { phrases(text).filter { !parse($0.text).food.isEmpty }.count > 1 }

    // MARK: Phrases

    private static let ignoredStarts = ["for breakfast", "for lunch", "for dinner", "for a snack", "for supper",
        "this morning", "today", "tonight", "i just had", "i just ate", "i had", "i ate", "we had", "just had", "just ate", "i drank", "had",
        "ate", "i've had", "ive had", "my", "also", "then", "and", "some more", "plus", "with", "it was", "it had", "about", "around", "like",
        "maybe", "roughly", "approximately"]

    /// The text cut at commas, new lines and joining words, with what joined each phrase to the one before. Names that
    /// contain a joining word ("mac and cheese") stay whole, and "no onions" / "without cheese" are left out.
    static func phrases(_ text: String) -> [(joiner: String, text: String)] {
        var t = " " + text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'") + " "
        t = amountsInOnePiece(t)
        for (said, meant) in sayings { t = t.replacingOccurrences(of: said, with: meant) }
        for name in joined where t.contains(name) {
            t = t.replacingOccurrences(of: name, with: name.replacingOccurrences(of: " ", with: "_"))
        }
        // A full stop ends a phrase, but not the one in "1.5 cups".
        t = t.replacingOccurrences(of: #"\.(?!\d)"#, with: ",", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[;\n•+&]"#, with: ",", options: .regularExpression)
        for word in ["and", "plus", "then", "followed by", "along with", "as well as"] {
            t = t.replacingOccurrences(of: " \(word) ", with: ", ")
        }
        for word in ["with", "w/", "on", "topped with", "in", "over"] { t = t.replacingOccurrences(of: " \(word) ", with: ",\u{1} ") }
        for word in ["without", "no", "minus", "hold the"] { t = t.replacingOccurrences(of: " \(word) ", with: ",\u{2} ") }
        return t.components(separatedBy: ",").compactMap { raw in
            if raw.hasPrefix("\u{2}") { return nil }
            let joiner = raw.hasPrefix("\u{1}") ? "with" : ""
            var p = raw.replacingOccurrences(of: "\u{1}", with: "").replacingOccurrences(of: "_", with: " ")
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":!?\"()")))
            var trimmed = true
            while trimmed {
                trimmed = false
                for s in ignoredStarts where p == s || p.hasPrefix(s + " ") {
                    p = String(p.dropFirst(s.count)).trimmingCharacters(in: CharacterSet(charactersIn: " :-"))
                    trimmed = true
                }
                for s in ["for breakfast", "for lunch", "for dinner", "for a snack", "for dessert", "today", "this morning", "tonight", "too", "please"]
                where p.hasSuffix(" " + s) {
                    p = String(p.dropLast(s.count + 1)).trimmingCharacters(in: .whitespaces)
                    trimmed = true
                }
            }
            return p.isEmpty ? nil : (joiner, p)
        }
    }

    /// Pairs whose second food means something else on its own.
    private static let sayings = [("fish and chips", "fish and french fries"), ("fish & chips", "fish and french fries"),
                                  ("fish n chips", "fish and french fries"),
                                  (" chips and salsa", " tortilla chips and salsa"), (" chips and guac", " tortilla chips and guac"),
                                  (" chips and queso", " tortilla chips and queso"), ("tortilla tortilla", "tortilla")]

    /// Amounts written with a comma or an "and" ("1,000 g", "1,5 cups", "two and a half cups", "a cup and a half of"),
    /// rewritten so cutting the text into phrases doesn't cut the number.
    private static func amountsInOnePiece(_ text: String) -> String {
        var t = text.replacingOccurrences(of: #"(?<![\d,])(\d{1,3}),(\d{3})(?!\d)"#, with: "$1$2", options: .regularExpression)
            .replacingOccurrences(of: #"(\d),(\d{1,2})(?!\d)"#, with: "$1.$2", options: .regularExpression)
        let w = t.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        var out: [String] = []
        var i = 0
        func half(_ at: Int) -> (add: Double, used: Int)? {
            guard at < w.count, w[at] == "and", at + 1 < w.count else { return nil }
            if at + 2 < w.count, ["a", "one"].contains(w[at + 1]), let v = ["half": 0.5, "quarter": 0.25, "third": 1.0 / 3][w[at + 2]] { return (v, 3) }
            if w[at + 1].contains("/"), let v = number(w[at + 1]), v < 1 { return (v, 2) }
            return nil
        }
        while i < w.count {
            if let n = number(w[i]), n >= 1 {
                if let h = half(i + 1) { out.append("\(n + h.add)"); i += 1 + h.used; continue }
                // "a cup and a half of rice", but not "an egg and a half bagel".
                if i + 1 < w.count, units[singular(w[i + 1])] != nil, let h = half(i + 2), i + 2 + h.used < w.count, w[i + 2 + h.used] == "of" {
                    out += ["\(n + h.add)", w[i + 1]]; i += 2 + h.used; continue
                }
            }
            out.append(w[i]); i += 1
        }
        if out.count != w.count { t = " " + out.joined(separator: " ") + " " }
        return t
    }

    /// Food names with a joining word or "&" in them, longest first, with their spaces.
    private static let joined: [String] = TypedFood.all.flatMap(\.names)
        .filter { n in n.contains("&") || [" and ", " with ", " on ", " in "].contains { n.contains($0) } }
        .sorted { $0.count > $1.count }

    // MARK: Amounts

    struct Phrase: Equatable {
        /// Nil when none was given.
        var quantity: Double? = nil
        var unit: String? = nil
        /// "small" 0.75 … "large" 1.3.
        var size: Double = 1
        var food: [String] = []
    }

    private static let numbers: [String: Double] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "dozen": 12, "couple": 2, "few": 3, "several": 4, "half": 0.5, "quarter": 0.25, "third": 1.0 / 3, "single": 1, "double": 2,
    ]
    private static let fractions: [Character: Double] = ["½": 0.5, "¼": 0.25, "¾": 0.75, "⅓": 1.0 / 3, "⅔": 2.0 / 3, "⅛": 0.125]
    private static let sizes: [String: Double] = ["small": 0.75, "little": 0.75, "mini": 0.5, "medium": 1, "regular": 1, "large": 1.3,
                                                  "big": 1.3, "huge": 1.6, "xl": 1.6, "tall": 1, "grande": 1.3, "venti": 1.6]
    private static let units: [String: String] = [
        "g": "g", "gram": "g", "gr": "g", "gm": "g", "kg": "kg", "kilo": "kg", "oz": "oz", "ounce": "oz", "lb": "lb", "pound": "lb",
        "ml": "ml", "millilitre": "ml", "milliliter": "ml", "l": "l", "liter": "l", "litre": "l",
        "cup": "cup", "tbsp": "tbsp", "tablespoon": "tbsp", "tb": "tbsp", "tsp": "tsp", "teaspoon": "tsp",
        "bowl": "bowl", "plate": "plate", "glass": "glass", "mug": "mug", "can": "can", "tin": "tin", "bottle": "bottle", "pint": "pint",
        "slice": "slice", "piece": "piece", "handful": "handful", "scoop": "scoop", "serving": "serving", "portion": "serving",
        "bag": "bag", "packet": "packet", "pack": "packet", "stick": "stick", "strip": "strip", "rasher": "rasher", "link": "link",
        "fillet": "fillet", "filet": "fillet", "patty": "patty", "wedge": "wedge", "stalk": "stalk", "spear": "spear", "floret": "floret", "block": "block",
        "bar": "bar", "square": "square", "bunch": "bunch", "leaf": "leaf", "leave": "leaf", "pat": "pat", "shot": "shot", "order": "serving", "helping": "serving",
        "pot": "pot", "tub": "pot", "box": "box", "drizzle": "drizzle", "splash": "splash", "dash": "splash", "bit": "bit", "side": "serving", "knob": "pat",
        "spoon": "tbsp", "spoonful": "tbsp", "dollop": "tbsp",
    ]
    /// Said about a food without changing which one it is.
    private static let neutral: Set<String> = [
        "of", "the", "some", "my", "with", "grilled", "roasted", "roast", "baked", "steamed", "cooked", "sauteed", "sautéed", "toasted", "fresh", "organic", "homemade",
        "hot", "cold", "iced", "plain", "sliced", "chopped", "diced", "shredded", "leftover", "raw", "whole", "free", "range", "extra", "really", "very",
        "nice", "good", "delicious", "medium-rare", "rare", "crispy", "creamy", "buttered", "warm", "frozen", "boneless", "skinless", "lean", "wild", "smoked",
        "seasoned", "salted", "unsalted", "more", "other", "about", "ripe", "pan", "seared", "bbq'd", "wholegrain", "full",
    ]

    static func parse(_ phrase: String) -> Phrase {
        var s = phrase.replacingOccurrences(of: "-", with: " ")
        for (c, v) in fractions { s = s.replacingOccurrences(of: String(c), with: " \(v) ") }
        // "200g", "2x", "x2"
        s = s.replacingOccurrences(of: #"(\d)([a-z])"#, with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: #"\bx ?(\d)"#, with: "$1", options: .regularExpression)
        var words = s.split(whereSeparator: { $0 == " " || $0 == "(" || $0 == ")" }).map(String.init)
        // "2% milk" is a kind of milk, not two of something.
        var out = Phrase()
        var amount: Double?
        while let w = words.first {
            if let v = number(w) {
                if let a = amount {
                    // "1 1/2" adds, "half a" and "a couple" don't.
                    if v < 1, a >= 1 { amount = a == 1 && !(phrase.first?.isNumber ?? false) ? v : a + v }
                    else if v == 1 || a == 1 { amount = a * v }
                    else if a < 1 { amount = a * v }
                    else { amount = v }
                } else { amount = v }
            } else if w == "x" || w == "of" || w == "another" || w == "to" || w == "or" {
                if w == "another" { amount = amount ?? 1 }
            } else if let size = sizes[w] {
                out.size *= size
            } else if out.unit == nil, let u = units[singular(w)], words.count > 1 || amount != nil {
                // "a side salad", "pot pie", "protein bar": a unit only when a food follows and it isn't the food's name.
                if isFoodName(words) { break }
                out.unit = u
            } else { break }
            words.removeFirst()
        }
        out.quantity = amount
        // An amount after the food: "chicken 200 g", "eggs x 2".
        if out.quantity == nil, words.count > 1 {
            // Anywhere after it: "steak 12 ounces medium rare".
            if let i = words.indices.dropFirst().first(where: { $0 + 1 < words.count && Double(words[$0]) != nil && units[singular(words[$0 + 1])] != nil }) {
                out.quantity = Double(words[i]); out.unit = units[singular(words[i + 1])]; words.removeSubrange(i...(i + 1))
            } else if let v = Double(words.last!) { out.quantity = v; words.removeLast() }
            if words.last == "x" { words.removeLast() }
        }
        // A size in the middle: "burrito bowl large".
        words = words.filter { w in
            if let size = sizes[w] { out.size *= size; return false }
            return true
        }
        // "pizza slice", "bacon strips": the unit after the food, unless together they name one ("sushi roll").
        if out.unit == nil, words.count > 1, let last = words.last, let u = units[singular(last)], !isFoodName(words) {
            out.unit = u; words.removeLast()
        }
        out.food = words.filter { !$0.isEmpty }
        return out
    }

    private static func number(_ w: String) -> Double? {
        if let v = Double(w) { return v }
        if let v = numbers[w] { return v }
        let parts = w.split(separator: "/")
        if parts.count == 2, let a = Double(parts[0]), let b = Double(parts[1]), b > 0 { return a / b }
        return nil
    }

    private static func singular(_ w: String) -> String {
        w == "glasses" ? "glass" : w == "patties" ? "patty" : w == "leaves" ? "leaf" : w == "boxes" ? "box" : w == "bunches" ? "bunch"
            : FoodSearchRanking.singular(w)
    }

    // MARK: Foods

    /// Every name in the table by its words, singular.
    private static let index: [String: TypedFood] = {
        var d: [String: TypedFood] = [:]
        for food in TypedFood.all { for name in food.names { d[key(words(name))] = d[key(words(name))] ?? food } }
        return d
    }()

    private static func words(_ s: String) -> [String] { s.split(separator: " ").map(String.init) }
    private static func key(_ words: [String]) -> String { words.map(singular).joined(separator: " ") }
    private static func isFoodName(_ words: [String]) -> Bool { index[key(words)] != nil }

    /// The longest name in the table found in the words, and what's left over that says something about the food.
    private static func known(_ words: [String]) -> (food: TypedFood, extra: [String])? {
        for length in stride(from: words.count, through: 1, by: -1) {
            // The last words first: "chocolate milk" is a milk, "banana bread" a bread.
            for start in stride(from: words.count - length, through: 0, by: -1) {
                if let food = index[key(Array(words[start..<start + length]))] {
                    let rest = words[..<start] + words[(start + length)...]
                    return (food, rest.filter { !neutral.contains($0) })
                }
            }
        }
        return nil
    }

    private static func twoFoods(_ p: Phrase, matched: FoodSearchResult, usda: LocalUSDA?) -> [(item: PhotoMeal.Item, match: FoodSearchResult)]? {
        guard let k = known(p.food), !k.extra.isEmpty, k.food.fdcId == matched.fdcId, let other = index[key(k.extra)], other.fdcId != k.food.fdcId,
              let a = usda?.food(fdcId: k.food.fdcId), let b = usda?.food(fdcId: other.fdcId) else { return nil }
        // The amount said belongs to the last one: "2 cream cheese bagels" is two bagels.
        let extraLast = k.extra.last == p.food.last
        var plain = p
        plain.quantity = nil; plain.unit = nil; plain.size = 1
        let name = display(p.food.filter { !neutral.contains($0) && !k.extra.contains($0) }.joined(separator: " "))
        var first = sized(extraLast ? plain : p, k.food, after: nil, named: name)
        var second = sized(extraLast ? p : plain, other, after: nil, named: display(k.extra.joined(separator: " ")))
        first.confidence = "low"; second.confidence = "low"
        return [(second, b), (first, a)]
    }

    /// The uncooked record of a food said to be raw ("raw ground beef"), when there is one.
    private static func rawRecord(_ p: Phrase, usda: LocalUSDA?) -> FoodSearchResult? {
        let said = p.food.filter { $0 == "raw" || !neutral.contains($0) }.joined(separator: " ")
        let query = FoodSearchRanking.usdaQuery(for: said), tokens = FoodSearchRanking.tokens(query)
        let pool = usda?.search(query, kinds: [.foundation, .srLegacy], limit: 40) ?? []
        return FoodSearchRanking.rank(query: said, generic: pool, branded: []).foods
            .first { $0.energyKcal > 0 && FoodSearchRanking.matchesAll($0.description, tokens: tokens) }
    }

    private static func resolve(_ p: Phrase, after: TypedFood?, usda: LocalUSDA?, logged: [FoodSearchResult])
        -> (food: (item: PhotoMeal.Item, match: FoodSearchResult), known: TypedFood?)? {
        let typed = p.food.joined(separator: " ")
        // The same name they've logged before: their food, their last portion.
        let name = key(p.food)
        if p.food.count > 1, let mine = logged.first(where: { key(words($0.description.lowercased().replacingOccurrences(of: ",", with: ""))) == name }) {
            // "Two scrambled eggs" counts eggs, not two of last time's portion: their nutrition, the amount as typed.
            if p.unit != nil || p.quantity != nil, let exact = known(p.food), exact.extra.isEmpty {
                return ((sized(p, exact.food, after: after, named: display(typed)), mine), exact.food)
            }
            let unit = mine.loggedUnit
            let usual = mine.defaultServingGrams
            let grams = weight(p) ?? (p.unit == nil && p.quantity != nil && unit.map { !$0.isWeight } == true
                ? p.quantity! * unit!.grams : usual * (p.quantity ?? 1)) * p.size
            return ((item(mine.description, grams, unit.flatMap { $0.isWeight ? nil : ($0.name, $0.grams) }), mine), nil)
        }
        let known = known(p.food)
        if let known, known.extra.isEmpty, let usual = usda?.food(fdcId: known.food.fdcId) {
            let match = p.food.contains("raw") && !FoodSearchRanking.words(usual.description).contains("raw") ? rawRecord(p, usda: usda) ?? usual : usual
            return ((sized(p, known.food, after: after, named: display(typed)), match), known.food)
        }
        // Not in the table, or more was said than it covers: every word has to be in the record's name.
        let asked = p.food.filter { !neutral.contains($0) }
        if !asked.isEmpty {
            let query = asked.joined(separator: " ")
            let pool = usda?.search(FoodSearchRanking.usdaQuery(for: query), kinds: [.foundation, .srLegacy, .survey], limit: 40) ?? []
            let extras = AvalonFoods.all.filter { FoodSearchRanking.matchesAll($0.description, tokens: asked) }
            let best = FoodSearchRanking.rank(query: query, generic: pool, branded: [], extras: extras).foods
                .first { $0.energyKcal > 0 && FoodSearchRanking.matchesAll($0.description, tokens: asked) }
            if let best {
                let serving = best.servingSize ?? known?.food.serving ?? 100
                let stand = TypedFood(names: [query], fdcId: best.fdcId, serving: serving, pieces: known?.food.pieces ?? [], cup: known?.food.cup ?? 0)
                var item = sized(p, stand, after: after, named: display(typed))
                if weight(p) == nil { item.confidence = "low" }
                return ((item, best), known?.food)
            }
        }
        // A food it knows, said in a way it doesn't ("tikka chicken"): that food, marked to check.
        if let known, let match = usda?.food(fdcId: known.food.fdcId) {
            var item = sized(p, known.food, after: after, named: display(typed))
            item.confidence = "low"
            return ((item, match), known.food)
        }
        return nil
    }

    private static func display(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// Grams when a weight or volume of water-like food was typed.
    private static func weight(_ p: Phrase) -> Double? {
        let q = p.quantity ?? 1
        switch p.unit {
        case "g", "ml": return q
        case "kg", "l": return q * 1000
        case "oz": return q * ServingUnit.ounce.grams
        case "lb": return q * ServingUnit.pound.grams
        default: return nil
        }
    }

    private static let drinks: Set<String> = ["coffee", "tea", "green tea", "latte", "cappuccino", "mocha"]
    private static let creamers: Set<String> = ["milk", "2% milk", "skim milk", "oat milk", "almond milk", "heavy cream", "half and half"]
    private static let cerealLike: Set<String> = ["cereal", "corn flakes", "granola", "oatmeal"]

    /// The phrase's amount of a food, in grams, with the unit it was said in.
    private static func sized(_ p: Phrase, _ food: TypedFood, after: TypedFood?, named: String) -> PhotoMeal.Item {
        if let g = weight(p) { return item(named, g, nil) }
        let q = p.quantity ?? 1
        let first = food.pieces.first
        if let unit = p.unit {
            if let piece = food.pieces.first(where: { $0.unit == unit }) { return item(named, q * piece.grams * p.size, (unit, piece.grams * p.size)) }
            let cup = food.cup > 0 ? food.cup : 0
            let one: Double? = switch unit {
            case "cup": cup > 0 ? cup : food.serving
            case "tbsp": cup > 0 ? cup / 16 : 15
            case "tsp": cup > 0 ? cup / 48 : 5
            case "glass", "mug": cup > 0 ? cup : 240
            case "bottle": 500
            case "pint": 473
            case "bowl": max(food.serving, cup * 1.5)
            case "plate": food.serving * 1.3
            case "handful": min(food.serving, 40)
            case "drizzle", "splash", "bit", "pat": min(food.serving, 10)
            // A slice or piece of something counted another way ("a piece of chicken").
            case "piece", "slice", "strip", "fillet": first?.grams ?? food.serving
            default: nil
            }
            let grams = (one ?? food.serving) * p.size
            return item(named, q * grams, unit == "serving" || one == nil ? nil : (unit, grams))
        }
        if p.quantity == nil, let after {
            // A splash in a coffee, and what goes on cereal, aren't a glass each.
            if creamers.contains(food.name) {
                if drinks.contains(after.name) { return item(named, 30, nil) }
                if cerealLike.contains(after.name) { return item(named, 125, nil) }
            }
        }
        if p.quantity != nil {
            if let first { return item(named, q * first.grams * p.size, (first.unit, first.grams * p.size)) }
            return item(named, q * food.serving * p.size, nil)
        }
        let grams = food.serving * p.size
        // No amount said: the usual serving, shown in pieces when it's a whole number of them.
        if let first, abs((food.serving / first.grams).rounded() - food.serving / first.grams) < 0.02, food.serving >= first.grams {
            return item(named, grams, (first.unit, first.grams * p.size))
        }
        return item(named, grams, nil)
    }

    private static func item(_ name: String, _ grams: Double, _ unit: (name: String, grams: Double)?) -> PhotoMeal.Item {
        let grams = min(max(grams, 1), ServingUnit.maxGrams)
        var i = PhotoMeal.Item(name: name, usdaQuery: name, grams: grams, raw: false, kcal: 0, protein: 0, carbs: 0, fat: 0)
        if let unit, unit.grams > 0 {
            i.count = grams / unit.grams
            i.unit = unit.name
            i.unitPlural = ["cup": "cups", "tbsp": "tbsp", "tsp": "tsp"][unit.name] ?? ServingUnit.pluralize(unit.name)
        }
        return i
    }
}
