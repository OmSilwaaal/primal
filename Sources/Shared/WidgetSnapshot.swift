import Foundation

/// Today's numbers, written by the app and read by the widgets through the shared App Group. The widget never
/// opens the app's database; it only reads this small snapshot.
struct WidgetSnapshot: Codable, Equatable {
    static let appGroup = "group.com.omsilwal.NutriCorePrimal"
    private static let key = "widgetSnapshot"

    var day: Date
    var calories: Double
    var calorieGoal: Double
    var waterLitres: Double
    var waterGoalLitres: Double
    var sunMinutes: Double
    var sunGoalMinutes: Double
    // Added later: missing from a snapshot an older version saved.
    var protein: Double? = nil, proteinGoal: Double? = nil
    var carbs: Double? = nil, carbGoal: Double? = nil
    var fat: Double? = nil, fatGoal: Double? = nil
    var burned: Double? = nil

    /// The widget's Add food button.
    static let addFoodURL = URL(string: "com.omsilwal.NutriCorePrimal://add")!

    var caloriesLeft: Double { max(0, calorieGoal - calories) }
    var progress: Double { calorieGoal > 0 ? min(1, calories / calorieGoal) : 0 }

    /// Before the app has written any numbers: the widget asks to be set up instead of showing made-up ones.
    static let empty = WidgetSnapshot(day: .now, calories: 0, calorieGoal: 0, waterLitres: 0, waterGoalLitres: 0,
                                      sunMinutes: 0, sunGoalMinutes: 0)
    var isEmpty: Bool { calorieGoal <= 0 }

    /// Example numbers, only for the widget gallery.
    static let placeholder = WidgetSnapshot(day: .now, calories: 1190, calorieGoal: 2000, waterLitres: 1.4,
                                            waterGoalLitres: 3.5, sunMinutes: 18, sunGoalMinutes: 30,
                                            protein: 62, proteinGoal: 110, carbs: 130, carbGoal: 240, fat: 41, fatGoal: 67, burned: 320)

    static func load() -> WidgetSnapshot? {
        guard let data = UserDefaults(suiteName: appGroup)?.data(forKey: key),
              let snap = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else { return nil }
        // Yesterday's numbers would be wrong today: start the new day at zero.
        guard Calendar.current.isDateInToday(snap.day) else {
            return WidgetSnapshot(day: .now, calories: 0, calorieGoal: snap.calorieGoal, waterLitres: 0,
                                  waterGoalLitres: snap.waterGoalLitres, sunMinutes: 0, sunGoalMinutes: snap.sunGoalMinutes,
                                  protein: 0, proteinGoal: snap.proteinGoal, carbs: 0, carbGoal: snap.carbGoal, fat: 0, fatGoal: snap.fatGoal, burned: 0)
        }
        return snap
    }

    /// Saves the snapshot; returns true if it changed (so the caller knows to reload widget timelines).
    /// Forgets today's snapshot (account deletion), so the widgets ask to be set up again.
    static func clear() {
        UserDefaults(suiteName: appGroup)?.removeObject(forKey: key)
    }

    @discardableResult
    func save() -> Bool {
        guard let defaults = UserDefaults(suiteName: Self.appGroup) else { return false }
        if Self.load() == self { return false }
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
        return true
    }
}
