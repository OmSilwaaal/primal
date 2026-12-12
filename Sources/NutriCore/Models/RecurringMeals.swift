import Foundation
import SwiftData

/// A meal that logs itself: the same food and portion on chosen days at a chosen time ("oats, 80 g, weekdays at
/// 7:30"). Made from a food you've logged (so it has all its nutrients), in Settings → Recurring meals.
struct RecurringMeal: Codable, Identifiable, Equatable {
    var id = UUID()
    var foodName: String
    var fdcId: Int
    var source: String
    /// Nutrients per 100 g, by USDA nutrient id (as `FoodSearchResult` keeps them).
    var per100g: [Int: Double]
    var grams: Double
    var unit: ServingUnit
    /// Calendar weekdays, 1 = Sunday … 7 = Saturday. Empty means every day.
    var weekdays: Set<Int>
    var hour: Int
    var minute: Int
    var isOn = true
    /// The day it last logged itself ("2026-12-11"), so it logs once a day even if removed afterwards.
    var lastLogged: String?

    var shortName: String { foodName.components(separatedBy: ",").first?.capitalized ?? foodName }
    var amountText: String { unit.describe(grams: grams) }
    var kcal: Double { (per100g[1008] ?? 0) * grams / 100 }

    func isDue(on date: Date, calendar: Calendar = .current) -> Bool {
        weekdays.isEmpty || weekdays.contains(calendar.component(.weekday, from: date))
    }

    /// When it's due on a day.
    func time(on date: Date, calendar: Calendar = .current) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) ?? date
    }

    /// "Every day", "Weekdays", "Weekends" or "Mon, Wed, Fri", then the time.
    var scheduleText: String {
        let time = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: .now)?
            .formatted(date: .omitted, time: .shortened) ?? ""
        let days: String
        switch weekdays {
        case [], Set(1...7): days = String(localized: "Every day")
        case [2, 3, 4, 5, 6]: days = String(localized: "Weekdays")
        case [1, 7]: days = String(localized: "Weekends")
        default:
            let symbols = Calendar.current.shortWeekdaySymbols
            // Monday first.
            days = [2, 3, 4, 5, 6, 7, 1].filter(weekdays.contains).map { symbols[$0 - 1] }.joined(separator: ", ")
        }
        return "\(days) · \(time)"
    }

    /// Made from a food in your log, due every day at the time it was logged.
    init(from food: FoodSearchResult, grams: Double, unit: ServingUnit, at date: Date = .now) {
        foodName = food.description
        fdcId = food.fdcId
        source = food.loggedSource ?? "USDA"
        per100g = Dictionary(food.foodNutrients.map { ($0.nutrientId, $0.value) }, uniquingKeysWith: { a, _ in a })
        self.grams = grams
        self.unit = unit
        weekdays = []
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        hour = c.hour ?? 8
        minute = c.minute ?? 0
    }

    /// The food again, per 100 g, ready to log.
    var food: FoodSearchResult {
        var f = FoodSearchResult(fdcId: fdcId, description: foodName, dataType: FoodSearchResult.loggedDataType,
                                 foodNutrients: per100g.map { FoodNutrientItem(nutrientId: $0.key, value: $0.value) })
        f.loggedSource = source
        return f
    }
}

@MainActor
enum RecurringMeals {
    static let storageKey = "recurringMeals"

    static func load() -> [RecurringMeal] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let meals = try? JSONDecoder().decode([RecurringMeal].self, from: data) else { return [] }
        return meals
    }

    static func save(_ meals: [RecurringMeal]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(meals), forKey: storageKey)
    }

    private static func dayKey(_ date: Date) -> String { date.formatted(.iso8601.year().month().day()) }

    /// Logs every meal that's due today and whose time has passed, once a day. Run when Home opens and whenever
    /// the app comes back. Returns what was logged.
    @discardableResult
    static func logDue(in context: ModelContext, now: Date = .now) -> [RecurringMeal] {
        var meals = load()
        let today = dayKey(now)
        var logged: [RecurringMeal] = []
        for i in meals.indices {
            let meal = meals[i]
            guard meal.isOn, meal.lastLogged != today, meal.isDue(on: now), meal.time(on: now) <= now else { continue }
            let entry = MealEntry(from: meal.food, servingSize: meal.grams)
            entry.unit = meal.unit
            entry.date = meal.time(on: now)
            MealLogger.log(entry, in: context)
            meals[i].lastLogged = today
            logged.append(meal)
        }
        if !logged.isEmpty { save(meals) }
        return logged
    }
}
