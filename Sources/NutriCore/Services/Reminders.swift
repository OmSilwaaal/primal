import Foundation
import UserNotifications

/// Opt-in local reminders in the brand voice. Nothing is scheduled, and permission isn't requested, until the
/// person turns a reminder on in Settings. No marketing notifications.
enum Reminders {
    enum Kind: String, CaseIterable {
        case eveningLog, morningSun

        var settingsKey: String { "reminder.\(rawValue)" }
        var hour: Int { self == .eveningLog ? 20 : 8 }
        var title: String { self == .eveningLog ? "ᛉ Avalon" : "ᛉ Morning light" }
        var body: String {
            self == .eveningLog
                ? "Log today's meals and water before you wind down."
                : "Ten minutes outside early helps set your body clock."
        }
    }

    static func isOn(_ kind: Kind) -> Bool { UserDefaults.standard.bool(forKey: kind.settingsKey) }

    /// Turns a reminder on (asking for permission the first time) or off. Returns false if permission was denied.
    @discardableResult
    static func set(_ kind: Kind, on: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard on else {
            center.removePendingNotificationRequests(withIdentifiers: [kind.rawValue])
            UserDefaults.standard.set(false, forKey: kind.settingsKey)
            return true
        }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else {
            UserDefaults.standard.set(false, forKey: kind.settingsKey)
            return false
        }
        let content = UNMutableNotificationContent()
        content.title = kind.title
        content.body = kind.body
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: kind.hour, minute: 0), repeats: true)
        try? await center.add(UNNotificationRequest(identifier: kind.rawValue, content: content, trigger: trigger))
        UserDefaults.standard.set(true, forKey: kind.settingsKey)
        return true
    }
}

// MARK: - Goals

extension Reminders {
    private static func prefix(_ goal: Goal) -> String { "goal.\(goal.id.uuidString)." }

    /// When a goal's reminder goes off: every day, its weekdays, or once on its date. Empty when it has none.
    static func triggers(for goal: Goal, now: Date = .now) -> [DateComponents] {
        guard goal.reminderMinutes >= 0 else { return [] }
        let hour = goal.reminderMinutes / 60, minute = goal.reminderMinutes % 60
        let cal = Calendar.current
        if let end = goal.end, end < cal.startOfDay(for: now) { return [] }
        if goal.isOneOff {
            var c = cal.dateComponents([.year, .month, .day], from: goal.start)
            c.hour = hour; c.minute = minute
            return [c]
        }
        if goal.weekdays.isEmpty { return [DateComponents(hour: hour, minute: minute)] }
        return goal.weekdays.map { DateComponents(hour: hour, minute: minute, weekday: $0) }
    }

    /// Schedules (or clears) a goal's reminder. Returns false when notifications aren't allowed.
    @discardableResult
    static func schedule(_ goal: Goal) async -> Bool {
        let key = prefix(goal), title = goal.title, triggers = triggers(for: goal), repeats = !goal.isOneOff
        await clear(prefix: key)
        guard !triggers.isEmpty else { return true }
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false else { return false }
        for (i, when) in triggers.enumerated() {
            let content = UNMutableNotificationContent()
            content.title = "ᛉ \(title)"
            content.body = String(localized: "One of your goals for today.")
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: "\(key)\(i)", content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: repeats)))
        }
        return true
    }

    static func cancel(_ goal: Goal) {
        let key = prefix(goal)
        Task { await clear(prefix: key) }
    }

    /// Clears reminders for goals that have ended (a repeating notification can't end by itself), and any left by
    /// goals that are gone.
    static func tidy(_ goals: [Goal]) {
        let live = goals.filter { !triggers(for: $0).isEmpty }.map(prefix)
        Task {
            let center = UNUserNotificationCenter.current()
            let stale = await center.pendingNotificationRequests().map(\.identifier)
                .filter { id in id.hasPrefix("goal.") && !live.contains { id.hasPrefix($0) } }
            if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
        }
    }

    /// Another account's goals are on this phone now: only theirs may remind.
    @MainActor
    static func replaceAll(with goals: [Goal]) {
        Task {
            await clear(prefix: "goal.")
            for goal in goals where goal.reminderMinutes >= 0 { await schedule(goal) }
        }
    }

    private static func clear(prefix: String) async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
    }
}
