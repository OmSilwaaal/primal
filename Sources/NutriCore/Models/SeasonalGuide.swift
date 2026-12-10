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

/// What's in season: six foods per season, a mix of plant and animal foods, for a temperate climate. The season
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
        return foods(for: season.kind).map { food in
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

    static func foods(for kind: Season.Kind) -> [SeasonalFood] {
        switch kind {
        case .spring: [
            food("asparagus", "Asparagus", "Among the first vegetables up after winter.",
                 ["Folate", "Vitamin K"], ["asparagus"]),
            food("strawberries", "Strawberries", "Late spring's first fruit.",
                 ["Vitamin C", "Manganese"], ["strawberry", "strawberries"]),
            food("peas", "Peas", "Garden and snap peas are picked from late spring.",
                 ["Fiber", "Vitamin K", "Thiamin"], ["pea", "peas"]),
            food("greens", "Spinach and spring greens", "Fast-growing leaves thrive in cool spring weather.",
                 ["Vitamin K", "Folate", "Vitamin A"], ["spinach", "lettuce", "arugula", "chard", "greens"]),
            food("eggs", "Eggs", "Hens lay the most as the days lengthen.",
                 ["Choline", "Vitamin B12", "Vitamin D"], ["egg", "eggs", "yolk", "yolks"]),
            food("chinook", "Salmon", "Spring chinook runs begin.",
                 ["Omega-3", "Vitamin D", "Selenium"], ["salmon"]),
        ]
        case .summer: [
            food("berries", "Berries", "Blueberries, raspberries and blackberries ripen.",
                 ["Vitamin C", "Manganese", "Fiber"],
                 ["blueberry", "blueberries", "raspberry", "raspberries", "blackberry", "blackberries"]),
            food("stonefruit", "Stone fruit", "Peaches, cherries and apricots at their sweetest.",
                 ["Vitamin C", "Potassium"], ["peach", "peaches", "cherry", "cherries", "apricot", "apricots", "plum", "plums"]),
            food("tomatoes", "Tomatoes", "Field tomatoes ripen in the summer heat.",
                 ["Vitamin C", "Potassium"], ["tomato", "tomatoes"]),
            food("corn", "Sweet corn", "Picked from midsummer.",
                 ["Fiber", "Thiamin"], ["corn"]),
            food("beans", "Green beans", "Bush and pole beans crop through summer.",
                 ["Vitamin K", "Vitamin C", "Fiber"], ["snap", "green beans", "string beans"]),
            food("sockeye", "Sockeye salmon", "The big sockeye and coho runs.",
                 ["Omega-3", "Vitamin D", "Vitamin B12"], ["salmon"]),
        ]
        case .autumn: [
            food("apples", "Apples and pears", "The orchard harvest.",
                 ["Vitamin C", "Fiber"], ["apple", "apples", "pear", "pears"]),
            food("squash", "Squash and pumpkin", "Harvested now and stored through the winter.",
                 ["Vitamin A", "Potassium"], ["squash", "pumpkin"]),
            food("sweetpotato", "Sweet potatoes", "Dug before the first frost.",
                 ["Vitamin A", "Fiber", "Potassium"], ["sweet potato", "sweet potatoes", "yam", "yams"]),
            food("brassicas", "Broccoli and Brussels sprouts", "Cool autumn weather suits them.",
                 ["Vitamin C", "Vitamin K", "Folate"], ["broccoli", "brussels", "cauliflower"]),
            food("oysters", "Oysters", "Back in season as the water cools, the months with an R.",
                 ["Zinc", "Vitamin B12", "Copper"], ["oyster", "oysters"]),
            food("venison", "Venison and game", "Hunting season in many places.",
                 ["Iron", "Vitamin B12", "Zinc"], ["venison", "deer", "elk", "bison", "boar", "moose"]),
        ]
        case .winter: [
            food("shellfish", "Oysters and mussels", "Cold-water shellfish are at their plumpest.",
                 ["Zinc", "Vitamin B12", "Iron"], ["oyster", "oysters", "mussel", "mussels", "clam", "clams", "scallop", "scallops"]),
            food("citrus", "Citrus", "Oranges, grapefruit and mandarins peak in winter.",
                 ["Vitamin C", "Folate"], ["orange", "oranges", "grapefruit", "lemon", "lemons", "mandarin", "mandarins", "tangerine"]),
            food("kale", "Kale and cabbage", "Hardy greens that keep growing in the cold.",
                 ["Vitamin K", "Vitamin C", "Vitamin A"], ["kale", "cabbage", "collards", "collard"]),
            food("roots", "Root vegetables", "Carrots, beets and parsnips store well through winter.",
                 ["Vitamin A", "Fiber", "Folate"], ["carrot", "carrots", "beet", "beets", "parsnip", "parsnips", "turnip", "turnips"]),
            food("oilyfish", "Sardines and herring", "Oily fish, a food source of vitamin D when there's less sun.",
                 ["Vitamin D", "Omega-3", "Calcium"], ["sardine", "sardines", "herring", "mackerel", "anchovy", "anchovies"]),
            food("ferments", "Sauerkraut and kimchi", "Fermented at harvest and kept through the winter.",
                 ["Vitamin C", "Vitamin K", "Fiber"], ["sauerkraut", "kimchi"]),
        ]
        }
    }
}
