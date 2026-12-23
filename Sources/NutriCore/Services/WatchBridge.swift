import SwiftData
import WatchConnectivity

/// The phone's side of the Apple Watch app: sends it today's numbers and recent foods, and logs what's tapped there.
@MainActor
final class WatchBridge: NSObject, WCSessionDelegate {
    static let shared = WatchBridge()
    private static let handledKey = "watch.handled"
    private var lastSent: WatchState?

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ today: WidgetSnapshot, meals: [MealEntry]) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isWatchAppInstalled else { return }
        let state = WatchState(today: today, foods: Self.foods(from: meals))
        guard state != lastSent else { return }
        if (try? WCSession.default.updateApplicationContext(state.message)) != nil { lastSent = state }
    }

    /// The latest foods, one per name.
    static func foods(from meals: [MealEntry], limit: Int = 8) -> [WatchFood] {
        var seen = Set<String>()
        return meals.sorted { $0.date > $1.date }.filter { seen.insert($0.foodName.lowercased()).inserted }.prefix(limit)
            .map { WatchFood(id: $0.id, name: $0.foodName, amount: $0.unit.describe(grams: $0.servingSize), kcal: $0.calories.rounded()) }
    }

    /// Logs one tap; false when it was already logged or can't be.
    @discardableResult
    static func apply(_ action: WatchAction, in context: ModelContext, defaults: UserDefaults = .standard) -> Bool {
        var handled = defaults.stringArray(forKey: handledKey) ?? []
        guard !handled.contains(action.id.uuidString), action.at <= .now.addingTimeInterval(300) else { return false }
        switch action.kind {
        case .water(let ml):
            guard (1...2000).contains(ml) else { return false }
            let start = Calendar.current.startOfDay(for: action.at), end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? .now
            let found = try? context.fetch(FetchDescriptor<DailyHydration>(predicate: #Predicate { $0.date >= start && $0.date < end }))
            let day = found?.first ?? {
                let new = DailyHydration()
                new.date = action.at
                context.insert(new)
                return new
            }()
            let ounces = ml / WaterSheet.mlPerOunce
            day.waterOunces += ounces
            HealthKitManager.shared.saveDietaryWater(ounces: ounces, date: action.at)
            try? context.save()
        case .food(let id):
            guard let meal = try? context.fetch(FetchDescriptor<MealEntry>(predicate: #Predicate { $0.id == id })).first else { return false }
            MealLogger.logAgain([meal], at: action.at, in: context)
        }
        handled.append(action.id.uuidString)
        defaults.set(Array(handled.suffix(100)), forKey: handledKey)
        return true
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let action = WatchAction(message: userInfo) else { return }
        Task { @MainActor in Self.apply(action, in: LocalStore.shared.container.mainContext) }
    }
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
