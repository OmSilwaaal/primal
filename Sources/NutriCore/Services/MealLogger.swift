import Foundation
import SwiftData

/// Single path for saving a meal so every entry point (search, barcode, AI scan) behaves the same.
@MainActor
enum MealLogger {
    static func log(_ entry: MealEntry, in context: ModelContext) {
        GoalLinker.willLog(in: context)
        context.insert(entry)
        do {
            try context.save()
        } catch {
            print("Failed to save meal: \(error)")
        }
        SocialService.shared.publish(entry)
        HealthKitManager.shared.saveMealSamples(forMeal: entry.id, calories: entry.calories, protein: entry.protein,
                                                date: entry.date)
    }

    /// A new portion for a logged meal: every nutrient rescales, and Apple Health and shared feeds follow.
    static func update(_ entry: MealEntry, grams: Double, unit: ServingUnit, in context: ModelContext) {
        entry.resize(to: grams)
        entry.unit = unit
        do {
            try context.save()
        } catch {
            print("Failed to save meal: \(error)")
        }
        SocialService.shared.publish(entry)   // an upsert: the shared copy takes the new numbers
        HealthKitManager.shared.replaceDietarySamples(forMeal: entry.id, calories: entry.calories,
                                                      protein: entry.protein, date: entry.date)
    }

    /// The same foods again, at the same portions.
    static func logAgain(_ entries: [MealEntry], at date: Date = .now, in context: ModelContext) {
        for entry in entries { log(entry.copied(to: date), in: context) }
    }

    static func delete(_ entry: MealEntry, in context: ModelContext) {
        let id = entry.id
        context.delete(entry)
        try? context.save()
        SocialService.shared.unpublish(mealId: id)
        HealthKitManager.shared.deleteDietarySamples(forMeal: id)
    }
}
