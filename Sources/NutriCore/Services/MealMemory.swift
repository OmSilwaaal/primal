import Foundation

/// Remembers the photo meals someone logs (the meal's name and how many grams of each food they logged), so a later
/// photo of the same meal starts from their own portions instead of the AI's fresh guess. Most people eat the same
/// handful of meals over and over, and their logged portions are a better start than any estimate from a photo.
///
/// A scan matches a remembered meal when its name and foods mostly agree (`minimumScore`); each food that matches a
/// remembered one moves most of the way to the remembered grams (more so the more often that meal was logged).
/// Foods counted in pieces and inferred extras are left to the AI, as in `PortionLearning`, and a remembered amount
/// more than 3× away from the new estimate is ignored as a different portion. Stored on the device only.
enum MealMemory {
    static let storageKey = "mealMemory.v1"
    static let keptMeals = 30
    static let minimumScore = 0.5

    struct Meal: Codable, Equatable {
        var name: String
        /// Food (as matching words, sorted and joined) → grams last logged.
        var foods: [String: Double]
        var times: Int
        var lastLogged: Date
    }

    static func key(_ name: String) -> String { PhotoMeal.words(name).sorted().joined(separator: " ") }

    private static func overlap(_ a: String, _ b: String) -> Double {
        let x = Set(a.split(separator: " ")), y = Set(b.split(separator: " "))
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        return Double(x.intersection(y).count) / Double(x.union(y).count)
    }

    /// The remembered food a scanned one is (most similar name, at least 60% of words shared).
    private static func food(for item: PhotoMeal.Item, in meal: Meal) -> String? {
        let k = key(item.name)
        return meal.foods.keys.map { ($0, overlap(key($0), k)) }.filter { $0.1 >= 0.6 }.max { $0.1 < $1.1 }?.0
    }

    /// The remembered meal a scan is, if any: half its name agreeing, half its foods.
    static func recall(mealName: String, items: [PhotoMeal.Item], in meals: [Meal]) -> Meal? {
        let eligible = items.filter(PortionLearning.applies)
        guard !eligible.isEmpty else { return nil }
        let name = key(mealName)
        // At least two foods in common (or the only food, for a one-food photo).
        let needed = min(2, eligible.count)
        var best: (meal: Meal, score: Double)?
        for meal in meals {
            let found = eligible.filter { food(for: $0, in: meal) != nil }.count
            guard found >= needed else { continue }
            let foodShare = Double(found) / Double(eligible.count)
            let named = overlap(name, key(meal.name))
            // Under another name it must be most of the same plate: rice on its own isn't last week's burrito bowl.
            if named < 0.3, Double(found) / Double(max(meal.foods.count, 1)) < 0.6 { continue }
            let score: Double = 0.5 * named + 0.5 * foodShare
            guard score >= minimumScore else { continue }
            if let b = best, b.score > score || (b.score == score && b.meal.lastLogged >= meal.lastLogged) { continue }
            best = (meal, score)
        }
        return best?.meal
    }

    /// The scan's foods with remembered portions blended in, and the remembered meal's name when one matched.
    static func apply(_ items: [PhotoMeal.Item], mealName: String,
                      _ defaults: UserDefaults = .standard) -> (items: [PhotoMeal.Item], remembered: String?) {
        guard let meal = recall(mealName: mealName, items: items, in: meals(defaults)) else { return (items, nil) }
        let w = meal.times >= 2 ? 0.85 : 0.7
        var changed = false
        let out = items.map { item -> PhotoMeal.Item in
            guard PortionLearning.applies(to: item), let f = food(for: item, in: meal), let remembered = meal.foods[f],
                  remembered > 0, (1.0 / 3...3).contains(remembered / item.grams) else { return item }
            changed = true
            return item.resized(to: exp((1 - w) * log(item.grams) + w * log(remembered)).rounded())
        }
        return changed ? (out, meal.name) : (items, nil)
    }

    /// Records a logged photo meal: merged into the remembered meal it matches, or added as a new one.
    static func record(mealName: String, logged: [(item: PhotoMeal.Item, grams: Double)], now: Date = .now,
                       _ defaults: UserDefaults = .standard) {
        let foods = Dictionary(logged.filter { PortionLearning.applies(to: $0.item) && $0.grams > 0 }
            .map { (key($0.item.name), $0.grams) }, uniquingKeysWith: { a, _ in a })
        guard !foods.isEmpty, !mealName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        var all = meals(defaults)
        let items = logged.map(\.item)
        if let match = recall(mealName: mealName, items: items, in: all),
           let i = all.firstIndex(of: match) {
            all[i].foods.merge(foods) { _, new in new }
            all[i].times += 1
            all[i].lastLogged = now
            all[i].name = mealName
        } else {
            all.append(Meal(name: mealName, foods: foods, times: 1, lastLogged: now))
        }
        all.sort { $0.lastLogged > $1.lastLogged }
        save(Array(all.prefix(keptMeals)), defaults)
    }

    static func reset(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: storageKey)
    }

    static func meals(_ defaults: UserDefaults = .standard) -> [Meal] {
        guard let data = defaults.data(forKey: storageKey) else { return [] }
        return (try? JSONDecoder().decode([Meal].self, from: data)) ?? []
    }

    private static func save(_ meals: [Meal], _ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(meals) { defaults.set(data, forKey: storageKey) }
    }
}
