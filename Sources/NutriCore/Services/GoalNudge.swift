import Foundation
import SwiftData
import UIKit
import UserNotifications

/// The one alert the app sends by itself: early evening, only on a day with goals still open, saying what's left
/// ("Protein, 34 g to go") while there's time to do something about it. Never when they're all hit, never more than
/// once a day, and it goes quiet if the app isn't opened for a couple of days. Settings › Goal check-in turns it off.
@MainActor
enum GoalNudge {
    static let settingsKey = "reminder.goals", id = "goals-left-today"
    /// Half past six: dinner, a walk and a few glasses of water are all still possible.
    static let hour = 18, minute = 30

    /// On unless it's been turned off. It still needs notifications to be allowed, which is asked for with the first
    /// goal or from Settings.
    /// Someone already getting the evening log reminder keeps just that one.
    static var isOn: Bool { UserDefaults.standard.object(forKey: settingsKey) as? Bool ?? !Reminders.isOn(.eveningLog) }

    /// Returns false when notifications aren't allowed.
    @discardableResult static func set(on: Bool) async -> Bool {
        UserDefaults.standard.set(on, forKey: settingsKey)
        guard on else { cancel(); return true }
        if await allow() { return true }
        UserDefaults.standard.set(false, forKey: settingsKey)
        return false
    }

    @discardableResult static func allow() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id + "-0", id + "-1"])
    }

    // MARK: What it says

    struct Message: Equatable { let title: String, body: String }

    /// What's still open on a day, or nil when nothing is. Goals for any few days a week are left out, as another day
    /// will do; so is an energy goal that's already gone past, which can't be put right by evening.
    static func message(goals: [Goal], log: GoalLog, metrics: [GoalMetric], on day: Date) -> Message? {
        let open = goals.sorted { $0.created < $1.created }.filter { goal in
            guard goal.isDue(on: day), !goal.isFlexible, !log.isDone(goal, on: day) else { return false }
            return !(goal.metric == GoalMetric.calories && log.value(goal.metric, on: day) > goal.target)
        }
        guard !open.isEmpty else { return nil }
        var lines = open.prefix(3).map { goal -> String in
            guard goal.isAutomatic, let metric = GoalMetric.find(goal.metric, in: metrics),
                  !goal.metric.hasPrefix(GoalMetric.foodPrefix) || goal.target > 1 else { return goal.title }
            let left = goal.target - log.value(goal.metric, on: day)
            let shown = left < 10 ? (left * 10).rounded(.up) / 10 : left.rounded(.up)
            return String(localized: "\(goal.title), \(GoalMetric.text(shown)) \(metric.unit) to go")
        }
        if open.count > 3 { lines.append(String(localized: "and \(open.count - 3) more")) }
        let title = open.count == 1 ? String(localized: "One goal left today") : String(localized: "\(open.count) goals left today")
        return Message(title: "ᛉ " + title, body: lines.joined(separator: " · "))
    }

    // MARK: Scheduling

    /// Called when the app is put away, with the day's log as it stands: this evening's alert says what's left now,
    /// or is taken away. Tomorrow's stands in case the app isn't opened, and is replaced when it is.
    static func refresh(in container: ModelContainer) {
        guard isOn, !ProcessInfo.processInfo.arguments.contains("-uiTestTabs") else { return cancel() }
        let task = UIApplication.shared.beginBackgroundTask()
        Task {
            await schedule(in: container)
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    private static func schedule(in container: ModelContainer) async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        let daylight = await HealthKitManager.shared.dailyDaylightMinutes(days: 1)
        let context = container.mainContext, cal = Calendar.current, now = Date.now, today = cal.startOfDay(for: now)
        guard let tomorrow = cal.date(byAdding: .day, value: 1, to: today) else { return }
        let goals = (try? context.fetch(FetchDescriptor<Goal>())) ?? []
        let profile = (try? context.fetch(FetchDescriptor<UserProfile>()))?.first
        let log = GoalLog(
            meals: (try? context.fetch(FetchDescriptor<MealEntry>(predicate: #Predicate { $0.date >= today }))) ?? [],
            hydrations: (try? context.fetch(FetchDescriptor<DailyHydration>(predicate: #Predicate { $0.date >= today }))) ?? [],
            sun: (try? context.fetch(FetchDescriptor<SunSession>(predicate: #Predicate { $0.start >= today }))) ?? [],
            daylight: daylight)
        let metrics = GoalMetric.all(goals: profile.map(NutrientGoals.from) ?? .default)
        cancel()
        for (i, day) in [today, tomorrow].enumerated() {
            guard let at = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day), at > now,
                  let say = message(goals: goals, log: log, metrics: metrics, on: day) else { continue }
            let content = UNMutableNotificationContent()
            content.title = say.title
            content.body = say.body
            content.sound = .default
            let when = cal.dateComponents([.year, .month, .day, .hour, .minute], from: at)
            try? await center.add(UNNotificationRequest(identifier: "\(id)-\(i)", content: content,
                                                        trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
        }
    }
}
