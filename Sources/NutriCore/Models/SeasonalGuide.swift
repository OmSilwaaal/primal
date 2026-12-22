import Foundation
import CoreLocation

/// One food that's at its best in a season, and why.
struct SeasonalFood: Identifiable, Hashable {
    let id: String
    let name: String
    /// One line on why now.
    let why: String
    /// What it's richest in.
    let nutrients: [String]
    /// Words in a logged food's name that count as eating it ("salmon" in "Fish, salmon, Atlantic, wild, raw"). An
    /// entry with a space ("sweet potato") must appear as that phrase.
    let words: Set<String>
}

/// A seasonal food and whether you've had it lately.
struct SeasonalPick: Identifiable, Hashable {
    let food: SeasonalFood
    let eaten: Bool
    var id: String { food.id }
}

/// What's in season: six meat, seafood, egg and dairy foods per season, for a temperate climate. The season
/// comes from the date and, when the phone knows roughly where it is, the hemisphere (July is winter in Sydney).
/// General guidance, not local harvest data.
enum SeasonalGuide {
    /// How far back a logged food counts as "had it lately".
    static let window = 14

    /// The phone's last known latitude, if location is allowed (no new fix is requested).
    static var latitude: Double? { CLLocationManager().location?.coordinate.latitude }

    static var currentSeason: Season { Season(date: .now, latitude: latitude) }

    static func picks(for season: Season, meals: [MealEntry], now: Date = .now) -> [SeasonalPick] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -window, to: Calendar.current.startOfDay(for: now)) ?? now
        let recent = meals.filter { $0.date >= cutoff }.map { (name: $0.foodName.lowercased(), words: words(in: $0.foodName)) }
        return foods(for: season.kind, careful: FoodSafety.isCareful).map { food in
            let eaten = recent.contains { meal in
                food.words.contains { $0.contains(" ") ? meal.name.contains($0) : meal.words.contains($0) }
            }
            return SeasonalPick(food: food, eaten: eaten)
        }
    }

    static func words(in name: String) -> Set<String> {
        Set(name.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
    }

    private static func food(_ id: String, _ name: String, _ why: String, _ nutrients: [String], _ words: [String]) -> SeasonalFood {
        SeasonalFood(id: id, name: name, why: why, nutrients: nutrients, words: Set(words))
    }

    /// Left out for anyone pregnant, postpartum or under 18 (see `FoodSafety`).
    private static let notCareful: Set = ["springmilk", "oysters", "organs", "shellfish"]

    static func foods(for kind: Season.Kind, careful: Bool) -> [SeasonalFood] {
        careful ? foods(for: kind).filter { !notCareful.contains($0.id) } : foods(for: kind)
    }

    static func foods(for kind: Season.Kind) -> [SeasonalFood] {
        switch kind {
        case .spring: [
            food("eggs", "Eggs", "Hens lay the most as the days lengthen.",
                 ["Choline", "Vitamin B12", "Vitamin D"], ["egg", "eggs", "yolk", "yolks"]),
            food("lamb", "Spring lamb", "Lambs born in late winter are ready from spring.",
                 ["Vitamin B12", "Zinc", "Iron"], ["lamb"]),
            food("chinook", "Salmon", "Spring chinook runs begin.",
                 ["Omega-3", "Vitamin D", "Selenium"], ["salmon"]),
            food("halibut", "Halibut", "The Pacific halibut season opens in spring.",
                 ["Selenium", "Vitamin B6", "Vitamin D"], ["halibut"]),
            food("springmilk", "Raw milk", "Cows back on fresh spring grass give their richest milk.",
                 ["Calcium", "Vitamin A", "Riboflavin"], ["milk", "kefir"]),
            food("chevre", "Fresh goat's cheese", "Made as kidding season brings the goats' milk in.",
                 ["Calcium", "Vitamin A", "Phosphorus"], ["goat", "chevre", "chèvre"]),
        ]
        case .summer: [
            food("sockeye", "Sockeye salmon", "The big sockeye and coho runs.",
                 ["Omega-3", "Vitamin D", "Vitamin B12"], ["salmon"]),
            food("tuna", "Albacore tuna", "Albacore are caught through the summer.",
                 ["Selenium", "Niacin", "Vitamin B12"], ["tuna", "albacore"]),
            food("crab", "Blue crab", "Crabs are at their fullest in the warm months.",
                 ["Zinc", "Copper", "Vitamin B12"], ["crab", "crabs"]),
            food("lobster", "Lobster", "The summer lobster season.",
                 ["Copper", "Zinc", "Selenium"], ["lobster", "lobsters"]),
            food("pasturebeef", "Grass-fed beef", "Cattle are on lush summer pasture.",
                 ["Iron", "Zinc", "Vitamin B12"], ["beef", "steak", "ribeye", "sirloin", "brisket"]),
            food("butter", "Pasture butter", "Summer grass turns butter yellow with vitamin A.",
                 ["Vitamin A", "Vitamin K2", "Vitamin E"], ["butter", "ghee", "cream"]),
        ]
        case .autumn: [
            food("oysters", "Oysters", "Back in season as the water cools, the months with an R.",
                 ["Zinc", "Vitamin B12", "Copper"], ["oyster", "oysters"]),
            food("venison", "Venison and game", "Hunting season in many places.",
                 ["Iron", "Vitamin B12", "Zinc"], ["venison", "deer", "elk", "bison", "boar", "moose"]),
            food("gamebirds", "Duck and game birds", "Duck, goose and pheasant come into season.",
                 ["Iron", "Selenium", "Niacin"], ["duck", "goose", "pheasant", "quail", "grouse"]),
            food("pork", "Pork", "Autumn is the traditional time to raise and cure pork.",
                 ["Thiamin", "Selenium", "Zinc"], ["pork", "bacon", "ham"]),
            food("organs", "Liver and organ meats", "Fresh offal with the autumn harvest of meat.",
                 ["Vitamin A", "Vitamin B12", "Copper"], ["liver", "heart", "kidney", "tongue", "sweetbread", "sweetbreads"]),
            food("agedcheese", "Aged cheese", "Cheese made from summer milk is ready to eat.",
                 ["Calcium", "Vitamin K2", "Phosphorus"], ["cheese", "cheddar", "gouda", "parmesan", "gruyere"]),
        ]
        case .winter: [
            food("shellfish", "Oysters and mussels", "Cold-water shellfish are at their plumpest.",
                 ["Zinc", "Vitamin B12", "Iron"], ["oyster", "oysters", "mussel", "mussels", "clam", "clams", "scallop", "scallops"]),
            food("oilyfish", "Sardines and herring", "Oily fish, a food source of vitamin D when there's less sun.",
                 ["Vitamin D", "Omega-3", "Calcium"], ["sardine", "sardines", "herring", "mackerel", "anchovy", "anchovies"]),
            food("cod", "Cod", "Winter is cod season in the North Atlantic.",
                 ["Iodine", "Selenium", "Vitamin B12"], ["cod"]),
            food("dungeness", "Dungeness crab", "The Dungeness season runs through the winter.",
                 ["Zinc", "Copper", "Selenium"], ["crab", "crabs"]),
            food("slowbeef", "Slow-cooked beef", "Shin, cheek and short rib for long, warming cooks.",
                 ["Iron", "Zinc", "Vitamin B12"], ["beef", "brisket", "short rib", "oxtail", "cheek", "shank"]),
            food("broth", "Bone broth", "Simmered from bones, rich in gelatin for the cold months.",
                 ["Protein", "Phosphorus", "Calcium"], ["broth", "bone broth", "stock"]),
        ]
        }
    }
}
