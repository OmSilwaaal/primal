import Foundation
import SwiftData

/// Kinds of food a goal can follow ("Eat fish"): a goal on one ticks itself when a food of that kind is logged. Worked
/// out from the food's name, so it covers everything already in the log.
struct FoodKind: Identifiable, Hashable {
    let id: String
    let name: String
    let icon: String
    /// Any of these words, singular, in a food's name.
    let words: Set<String>
    /// Said in a goal's title, besides the name.
    var also: Set<String> = []
    /// Words that mean it's something else ("fish oil", "corn syrup").
    var not: Set<String> = []

    var metricID: String { GoalMetric.foodPrefix + id }

    private static let sweets: Set<String> = ["juice", "jam", "jelly", "pie", "candy", "syrup", "soda", "drink", "flavor", "flavored", "cake", "muffin",
                                              "cookie", "oil", "vinegar", "extract", "sorbet", "popsicle", "gummy", "tart", "sauce", "powder"]

    static let all: [FoodKind] = [
        .init(id: "fish", name: "Fish", icon: "fish",
              words: ["fish", "salmon", "tuna", "cod", "sardine", "mackerel", "trout", "halibut", "tilapia", "herring", "anchovy", "haddock", "snapper",
                      "bass", "sushi", "sashimi", "shrimp", "prawn", "crab", "lobster", "oyster", "mussel", "clam", "scallop", "squid", "octopus",
                      "calamari", "seafood", "roe", "caviar", "pollock", "catfish", "swordfish", "ceviche", "poke", "eel", "mahi"],
              also: ["seafood", "shellfish"], not: ["oil", "sauce", "swedish", "cracker"]),
        .init(id: "vegetables", name: "Vegetables", icon: "carrot",
              words: ["vegetable", "veggie", "broccoli", "spinach", "kale", "carrot", "lettuce", "salad", "cabbage", "cauliflower", "zucchini", "courgette",
                      "cucumber", "tomato", "asparagus", "brussels", "celery", "eggplant", "aubergine", "pea", "chard", "arugula", "beet", "radish",
                      "mushroom", "squash", "pumpkin", "artichoke", "okra", "leek", "onion", "bok", "collard", "edamame", "sauerkraut", "kimchi",
                      "capsicum", "fennel", "turnip", "parsnip", "watercress", "coleslaw", "slaw", "ratatouille", "greens", "peppers"],
              also: ["veg", "vege", "veggie", "green", "salad"],
              not: ["ketchup", "chip", "ring", "powder", "oil", "pie", "latte", "bread", "cake", "protein", "dressing", "spice"]),
        .init(id: "fruit", name: "Fruit", icon: "apple.logo",
              words: ["fruit", "apple", "banana", "orange", "berry", "strawberry", "blueberry", "raspberry", "blackberry", "cranberry", "grape", "melon",
                      "watermelon", "cantaloupe", "mango", "pineapple", "peach", "pear", "plum", "cherry", "kiwi", "kiwifruit", "papaya", "grapefruit",
                      "clementine", "mandarin", "tangerine", "apricot", "nectarine", "fig", "date", "pomegranate", "guava", "lychee", "passionfruit", "persimmon"],
              not: sweets.union(["bread", "pepper"])),
        .init(id: "berries", name: "Berries", icon: "circle.hexagongrid",
              words: ["berry", "strawberry", "blueberry", "raspberry", "blackberry", "cranberry", "acai"], not: sweets),
        .init(id: "eggs", name: "Eggs", icon: "oval.portrait", words: ["egg", "omelette", "omelet", "frittata", "shakshuka", "quiche"],
              not: ["noodle", "roll", "nog", "chocolate", "substitute"]),
        .init(id: "poultry", name: "Chicken or turkey", icon: "bird", words: ["chicken", "turkey", "duck", "poultry"],
              also: ["chicken", "turkey"], not: ["broth", "stock", "bouillon", "flavor"]),
        .init(id: "redmeat", name: "Red meat", icon: "flame",
              words: ["beef", "steak", "lamb", "pork", "bison", "venison", "veal", "ribeye", "sirloin", "brisket", "burger", "hamburger", "cheeseburger", "mutton", "goat"],
              also: ["beef", "steak"], not: ["cheese", "milk", "broth", "stock", "veggie", "vegetarian", "plant", "impossible", "cauliflower", "salmon", "turkey", "chicken"]),
        .init(id: "organs", name: "Organ meat", icon: "heart",
              words: ["liver", "kidney", "heart", "tongue", "sweetbread", "tripe", "pate", "pâté", "liverwurst", "haggis", "gizzard", "organ"],
              also: ["organ", "offal", "liver"], not: ["bean", "artichoke", "oil", "romaine", "palm", "celery"]),
        .init(id: "dairy", name: "Dairy", icon: "cup.and.saucer",
              words: ["milk", "yogurt", "yoghurt", "cheese", "kefir", "skyr", "cottage", "mozzarella", "cheddar", "parmesan", "feta", "latte", "cappuccino"],
              not: ["almond", "oat", "soy", "coconut", "rice", "cashew", "vegan", "chocolate", "cake", "cracker"]),
        .init(id: "beans", name: "Beans or lentils", icon: "leaf",
              words: ["bean", "lentil", "chickpea", "hummus", "falafel", "dal", "daal", "edamame", "legume", "tofu", "tempeh"],
              also: ["bean", "lentil", "legume", "pulse"], not: ["coffee", "green", "vanilla", "jelly", "sprout", "cocoa"]),
        .init(id: "nuts", name: "Nuts or seeds", icon: "tree",
              words: ["nut", "almond", "walnut", "cashew", "pecan", "pistachio", "hazelnut", "macadamia", "peanut", "chia", "flaxseed", "flax", "seed", "tahini"],
              also: ["nut", "seed"], not: ["milk", "oil", "extract", "doughnut", "seedless", "cookie", "candy"]),
        .init(id: "fermented", name: "Fermented food", icon: "bubbles.and.sparkles",
              words: ["kefir", "kimchi", "sauerkraut", "yogurt", "yoghurt", "kombucha", "miso", "tempeh", "natto", "skyr"], also: ["fermented", "probiotic"]),
        .init(id: "wholegrains", name: "Whole grains", icon: "laurel.leading",
              words: ["oat", "oatmeal", "quinoa", "barley", "buckwheat", "bulgur", "farro", "wholewheat", "wholegrain", "millet", "porridge", "granola", "muesli"],
              also: ["grain", "oat"], not: ["milk", "cookie", "bar"]),
    ]

    /// A food's words, singular and lowercase.
    static func words(in name: String) -> Set<String> {
        Set(name.lowercased().split { !$0.isLetter }.map { one(String($0)) })
    }

    private static let vocabulary = all.reduce(into: Set<String>()) { $0.formUnion($1.words); $0.formUnion($1.also); $0.formUnion($1.not) }

    /// A word in the singular. "Veggies" and "cookies" lose only their s; "peppers" and "greens" mean the vegetables
    /// where "pepper" and "green" needn't.
    static func one(_ word: String) -> String {
        if word == "peppers" || word == "greens" { return word }
        if word.hasSuffix("ies"), vocabulary.contains(String(word.dropLast())) { return String(word.dropLast()) }
        return FoodSearchRanking.singular(word)
    }

    private func matches(_ food: Set<String>) -> Bool { !words.isDisjoint(with: food) && not.isDisjoint(with: food) }

    /// Whether a logged food counts for a "food:…" metric: one of the kinds, or the words themselves ("food:salmon").
    static func counts(_ name: String, for metric: String) -> Bool {
        let wanted = String(metric.dropFirst(GoalMetric.foodPrefix.count)), food = words(in: name)
        if let kind = byID[wanted] {
            // A dish is as good as its parts: "Salmon with rice and broccoli" is fish and vegetables. What rules a food
            // out only rules out the part it's said in ("Chicken with fish sauce" isn't fish, but is chicken).
            return parts(name).contains(where: kind.matches)
        }
        let asked = words(in: wanted)
        return !asked.isEmpty && asked.isSubset(of: food)
    }

    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static func kind(_ metric: String) -> FoodKind? {
        metric.hasPrefix(GoalMetric.foodPrefix) ? byID[String(metric.dropFirst(GoalMetric.foodPrefix.count))] : nil
    }

    private static func parts(_ name: String) -> [Set<String>] {
        name.lowercased().replacingOccurrences(of: #"\b(with|and|on|over|in)\b|&|\+"#, with: "|", options: .regularExpression)
            .split(separator: "|").map { words(in: String($0)) }
    }
}

// MARK: - Reading a goal's title

extension GoalMetric {
    static let foodPrefix = "food:"

    /// What a goal follows, by its stored id: a metric in the list, or a food of someone's own ("food:salmon").
    static func find(_ id: String, in metrics: [GoalMetric]) -> GoalMetric? {
        if let m = metrics.first(where: { $0.id == id }) { return m }
        guard id.hasPrefix(foodPrefix), id.count > foodPrefix.count else { return nil }
        let name = String(id.dropFirst(foodPrefix.count))
        return food(id: id, name: name.prefix(1).uppercased() + name.dropFirst(), icon: "fork.knife")
    }

    static func food(id: String, name: String, icon: String) -> GoalMetric {
        GoalMetric(id: id, name: name, unit: String(localized: "logged"), icon: icon, step: 1, suggested: 1)
    }

    /// What a goal called this would follow in the log, if anything: "Eat fish" the fish logged, "100 g protein" the
    /// protein. Nil for what a log can't show ("Sleep by 10"), and for goals about having less of something, which
    /// logging it shouldn't tick.
    static func inferred(from title: String, in metrics: [GoalMetric]) -> (metric: String, target: Double)? {
        let lower = title.lowercased()
        let said = lower.split { !$0.isLetter }.map { FoodKind.one(String($0)) }
        let words = Set(said)
        let against: Set<String> = ["no", "not", "less", "without", "avoid", "stop", "skip", "limit", "cut", "quit", "under", "fewer", "reduce", "before", "after",
                                    "until", "never", "don", "low", "plan", "prep", "buy", "cook", "try", "new", "every"]
        guard !said.isEmpty, words.isDisjoint(with: against) else { return nil }
        let number = lower.range(of: #"\d+([.,]\d+)?"#, options: .regularExpression)
            .flatMap { Double(lower[$0].replacingOccurrences(of: ",", with: ".")) }

        let named: [(Set<String>, String)] = [
            (["protein"], "pro"), (["fiber", "fibre"], "fib"), (["water", "hydrate", "hydration"], water), (["omega"], "o3"), (["iron"], "fe"),
            (["calcium"], "ca"), (["magnesium"], "mg"), (["potassium"], "k"), (["zinc"], "zn"), (["choline"], "chol"), (["outside", "outdoor", "sunlight"], sun),
        ]
        if let id = named.first(where: { !$0.0.isDisjoint(with: words) })?.1, let m = metrics.first(where: { $0.id == id }) {
            // A number is the target when it's one that could be ("100 g protein"), not "protein with 3 meals".
            let fits = number.map { $0 >= m.suggested * 0.25 && $0 <= m.suggested * 4 } ?? false
            return (id, fits ? number! : m.suggested)
        }
        let times = number.map { $0 >= 1 && $0 <= 8 ? $0.rounded() : 1 } ?? 1
        // The most particular kind first: berries before fruit.
        for kind in FoodKind.all.sorted(by: { $0.words.count < $1.words.count }) {
            let own = FoodKind.words(in: kind.name).subtracting(["or", "food", "meat", "red", "whole"])
            if !own.union(kind.also).isDisjoint(with: words) || (kind.id == "redmeat" && words.isSuperset(of: ["red", "meat"])) {
                return (kind.metricID, times)
            }
        }
        // "Eat salmon", "Have an avocado": that food.
        guard let first = said.first, ["eat", "have", "add"].contains(first) else { return nil }
        let filler: Set<String> = ["eat", "have", "add", "a", "an", "some", "more", "the", "my", "of", "each", "day", "daily", "week", "enough", "one", "two", "three",
                                   "real", "healthy", "good", "at", "least", "time", "per", "to", "in"]
        let food = said.filter { !filler.contains($0) }
        let vague: Set<String> = ["breakfast", "lunch", "dinner", "meal", "snack", "home", "food", "well", "clean", "slowly", "early", "together", "family", "screen", "dessert"]
        guard (1...2).contains(food.count), vague.isDisjoint(with: food) else { return nil }
        return (foodPrefix + food.joined(separator: " "), times)
    }
}

// MARK: - Goals and what's just been logged

@MainActor
enum GoalLinker {
    private static let doneKey = "goalsLinkedToLog.v1"

    /// Once: goals made before food could tick them, which were hand-ticked for want of anything better, start
    /// following the log when their title says what to follow. Days ticked by hand stay ticked. Afterwards the choice
    /// made in the editor stands.
    static func linkOlderGoals(in context: ModelContext) {
        guard !UserDefaults.standard.bool(forKey: doneKey) else { return }
        UserDefaults.standard.set(true, forKey: doneKey)
        link((try? context.fetch(FetchDescriptor<Goal>())) ?? [], profile: (try? context.fetch(FetchDescriptor<UserProfile>()))?.first)
        try? context.save()
    }

    static func link(_ goals: [Goal], profile: UserProfile?) {
        let metrics = GoalMetric.all(goals: profile.map(NutrientGoals.from) ?? .default)
        for goal in goals where goal.metric.isEmpty {
            guard let found = GoalMetric.inferred(from: goal.title, in: metrics) else { continue }
            goal.metric = found.metric
            goal.target = found.target
        }
    }

    private static var before: Set<UUID>?

    private static func done(in context: ModelContext) -> (goals: [Goal], done: Set<UUID>) {
        let today = Calendar.current.startOfDay(for: .now)
        let goals = ((try? context.fetch(FetchDescriptor<Goal>())) ?? []).filter { $0.isDue(on: today) && $0.isAutomatic }
        // Water and time outside aren't what a food changes, except for the water in it, so they're left to their tiles.
        let food = goals.filter { $0.metric != GoalMetric.water && $0.metric != GoalMetric.sun }
        guard !food.isEmpty else { return ([], []) }
        let log = GoalLog(meals: (try? context.fetch(FetchDescriptor<MealEntry>(predicate: #Predicate { $0.date >= today }))) ?? [])
        return (food, Set(food.filter { log.isDone($0, on: today) }.map(\.id)))
    }

    /// Call before saving a food. Once it (and any logged along with it) is in, says which goals that finished.
    static func willLog(in context: ModelContext) {
        guard before == nil else { return }
        before = done(in: context).done
        Task {
            try? await Task.sleep(for: .seconds(2.2))   // after "Logged …" has been read
            let was = before ?? []
            before = nil
            let now = done(in: context), new = now.goals.filter { now.done.contains($0.id) && !was.contains($0.id) }
            guard let first = new.first else { return }
            Haptics.success()
            ToastCenter.shared.show(new.count == 1 ? String(localized: "Goal done: \(first.title)")
                                    : String(localized: "\(new.count) goals done"), branded: true)
        }
    }
}
