import Foundation

/// Pounds, feet and miles, or kilos, centimetres and kilometres. Everything is stored in metric; this only changes
/// what's shown and typed. Follows the phone's region until someone picks one in Settings. Food stays in grams.
enum Units: String, CaseIterable, Identifiable {
    case automatic, metric, imperial
    var id: Self { self }

    static let storageKey = "unitSystem"

    var title: String {
        switch self {
        case .automatic: String(localized: "Automatic")
        case .metric: String(localized: "Metric (kg, cm, km)")
        case .imperial: String(localized: "US (lb, in, mi)")
        }
    }

    static var choice: Units { UserDefaults.standard.string(forKey: storageKey).flatMap(Units.init) ?? .automatic }
    static var isImperial: Bool {
        switch choice {
        case .metric: false
        case .imperial: true
        case .automatic: Locale.current.measurementSystem == .us
        }
    }

    private static let lbPerKg = 2.2046226218
    static var weightUnit: String { isImperial ? "lb" : "kg" }
    static var spokenWeight: String { isImperial ? "pounds" : "kilograms" }
    static func weight(_ kg: Double) -> Double { isImperial ? kg * lbPerKg : kg }
    static func kg(fromShown value: Double) -> Double { isImperial ? value / lbPerKg : value }

    static var heightUnit: String { isImperial ? "in" : "cm" }
    static func height(_ cm: Double) -> Double { isImperial ? cm / 2.54 : cm }
    static func cm(fromShown value: Double) -> Double { isImperial ? value * 2.54 : value }

    /// "0.8 km" under 10, whole ones beyond.
    static func distance(metres: Double) -> String {
        let d = metres / (isImperial ? 1609.344 : 1000), unit = isImperial ? "mi" : "km"
        return d < 10 ? String(format: "%.1f \(unit)", d) : "\(Int(d.rounded())) \(unit)"
    }
}

/// Today's calendar day where the person is, as "2026-12-22": for things that happen once a day.
enum DayKey {
    static func string(_ date: Date = .now, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

/// How close to the calorie target counts as hitting it: the same everywhere (Home, Goals, the brief, scores).
enum CalorieTarget {
    static let onTarget = 0.9...1.1
}

/// Whether food tips must leave out raw animal foods and liver: someone pregnant, just postpartum or under 18.
enum FoodSafety {
    static let storageKey = "carefulFoodTips"
    static var isCareful: Bool { UserDefaults.standard.bool(forKey: storageKey) }

    static func update(from profile: UserProfile?) {
        guard let profile else { return }
        UserDefaults.standard.set(profile.needsCarefulFoodTips, forKey: storageKey)
    }

    static let note = "While pregnant, postpartum or under 18: have meat, fish, shellfish and eggs fully cooked and dairy pasteurised. In pregnancy, skip liver and cod liver oil too (too much vitamin A)."
}
