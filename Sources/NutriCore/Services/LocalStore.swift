import Foundation
import SwiftData
import WidgetKit

/// Everything the app keeps on this phone, kept apart per account. Each account has its own database file and its own
/// copy of the per-person settings, so signing out never loses anything and the next person never sees (or uploads)
/// someone else's meals. What a guest logs moves into the first account they create.
@MainActor
final class LocalStore: ObservableObject {
    static let shared = LocalStore()
    static let guest = "guest"

    static let models: [any PersistentModel.Type] = [
        MealEntry.self, UserProfile.self, DailyHydration.self,
        SourceBatch.self, Supplier.self, BiomarkerReading.self,
        OutcomeLog.self, SunSession.self, Goal.self,
    ]

    /// Settings that describe the person rather than the phone (haptics, language and so on stay with the phone).
    static let personalKeys = [
        "hasCompletedOnboarding", "accountDismissedPaywall", "accountDisplayName", "legalAcceptedVersion", "legalAcceptedAt", "homeLayout",
        "mealMemory.v1", "plateCm", "portionLearning.v1", "portionLearning.weighed.v1", "recurringMeals",
        "goalCalendarIdentifier", "goalsToCalendar", "sunGoalMinutes", "sunTimerStart", "sunTimerExposure",
        "dietMode", "dietStartDate", "fatPctMin", "fatPctMax", "healthPrimingPending",
        "dailyBriefLastShown", "dailyBriefSeenDay", "targetHitDay", "carefulFoodTips",
        "goalsLinkedToLog.v1", "foodShelf.v1", "pendingUnpublish", "pendingMealPurge", "pendingGoalPurge", "tourSeen",
    ]

    /// Which account has which database file, by lowercase account id (or `guest`).
    struct Owners: Codable, Equatable {
        static let originalFile = "default.store"
        /// Nil until someone signs in or skips: the original file belongs to whoever comes first.
        var current: String?
        var files: [String: String] = [:]

        var currentFile: String { current.flatMap { files[$0] } ?? Self.originalFile }

        /// Makes `owner` current. True when that means opening a different file.
        mutating func adopt(_ owner: String, newFile: () -> String = { "account-\(UUID().uuidString).store" }) -> Bool {
            guard owner != current else { return false }
            let before = currentFile
            if files[owner] == nil {
                if current == nil || current == LocalStore.guest {
                    // Nobody's data yet, or a guest's who is now signing up: it becomes this account's.
                    files[owner] = before
                    if let current { files[current] = nil }
                } else {
                    files[owner] = newFile()
                }
            }
            current = owner
            return currentFile != before
        }
    }

    @Published private(set) var container: ModelContainer
    /// Changes when a different database opens, so the screens showing the old one are rebuilt.
    @Published private(set) var file: String

    private static let ownersKey = "localStore.owners"
    private var owners: Owners

    private init() {
        let saved = UserDefaults.standard.data(forKey: Self.ownersKey).flatMap { try? JSONDecoder().decode(Owners.self, from: $0) }
        owners = saved ?? Owners()
        file = owners.currentFile
        container = Self.open(owners.currentFile)
    }

    private static func open(_ file: String) -> ModelContainer {
        let schema = Schema(models)
        let original = ModelConfiguration(schema: schema)
        let config = file == Owners.originalFile ? original
            : ModelConfiguration(schema: schema, url: original.url.deletingLastPathComponent().appendingPathComponent(file))
        do {
            return try ModelContainer(for: schema, configurations: config)
        } catch {
            // As SwiftUI's own modelContainer(for:) does: carrying on with an empty store would look like lost data.
            fatalError("Couldn't open the database: \(error)")
        }
    }

    /// Someone signed in (their account id) or skipped sign-in (`guest`). Call before showing them any screen.
    func adopt(_ owner: String) {
        let owner = owner.lowercased(), previous = owners.current
        let switched = owners.adopt(owner)
        if switched {
            if let previous { stash(for: previous) }
            restore(for: owner)
            forgetInMemory()
            container = Self.open(owners.currentFile)
            file = owners.currentFile
            GoalNudge.cancel()
            // The last person's goal reminders stop, and this person's start.
            Reminders.replaceAll(with: (try? container.mainContext.fetch(FetchDescriptor<Goal>())) ?? [])
        }
        if owner != previous { UserDefaults.standard.set(try? JSONEncoder().encode(owners), forKey: Self.ownersKey) }
    }

    /// Erases the current person's data from this phone: every model, their settings and the widgets' copy of today.
    func eraseCurrent() {
        let context = container.mainContext
        for goal in (try? context.fetch(FetchDescriptor<Goal>())) ?? [] { GoalCalendar.remove(goal); Reminders.cancel(goal) }
        for model in Self.models { try? context.delete(model: model) }
        try? context.save()
        for key in Self.personalKeys { UserDefaults.standard.removeObject(forKey: key) }
        for kind in Reminders.Kind.allCases { Task { await Reminders.set(kind, on: false) } }
        GoalNudge.cancel()
        Task { await PlaceHoursLoader.shared.clear() }
        forgetInMemory()
        // The emptied store is free for whoever comes next, unless a guest already has one of their own.
        if let current = owners.current, current != Self.guest {
            let emptied = owners.currentFile
            owners.files[current] = nil
            if owners.files[Self.guest] == nil { owners.files[Self.guest] = emptied }
            owners.current = Self.guest
            restore(for: Self.guest)
            if owners.currentFile != emptied {
                container = Self.open(owners.currentFile)
                file = owners.currentFile
            }
            UserDefaults.standard.set(try? JSONEncoder().encode(owners), forKey: Self.ownersKey)
        }
    }

    private func stashKey(_ owner: String) -> String { "localStore.settings.\(owner)" }

    private func stash(for owner: String) {
        var values: [String: Any] = [:]
        for key in Self.personalKeys { values[key] = UserDefaults.standard.object(forKey: key) }
        UserDefaults.standard.set(values, forKey: stashKey(owner))
    }

    private func restore(for owner: String) {
        let values = UserDefaults.standard.dictionary(forKey: stashKey(owner)) ?? [:]
        for key in Self.personalKeys {
            if let value = values[key] { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UserDefaults.standard.removeObject(forKey: stashKey(owner))
    }

    private func forgetInMemory() {
        AskChat.shared.clear()
        FoodShelf.shared.reload()
        AIService.shared.cancel()
        SocialService.shared.reset()
        WidgetSnapshot.clear()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
