import Foundation
import SwiftData

/// A goal you set yourself on the Goals page ("Organ meat", "Morning sun"), shown on the calendar on each day it's
/// due and ticked off day by day. Four schedules: once on a date, every day, on chosen weekdays, or a number of times a
/// week on whichever days suit — the last three from a start date, optionally until an end date.
///
/// A goal with a `metric` (protein, water, time outside, any nutrient) ticks itself off from the log once the day
/// reaches `target` (see `GoalLog`); one without is ticked by hand.
@Model
final class Goal {
    var id: UUID = UUID()
    var title: String = ""
    /// SF Symbol.
    var icon: String = "target"
    /// First day it's due (start of day).
    var start: Date = Date()
    /// Last day it's due (start of day); nil runs on. A one-off goal has `end == start`.
    var end: Date? = nil
    /// Calendar weekday numbers (1 = Sunday … 7 = Saturday) it's due on; empty means every day.
    var weekdays: [Int] = []
    /// Days it was done (start of day).
    var doneDays: [Date] = []
    var created: Date = Date()
    /// Its event in Apple Calendar (`GoalCalendar`), or empty when it isn't there.
    var calendarEventID: String = ""
    // Everything below came later; each has a default so older databases open as they are.
    /// What the log is measured on (`GoalMetric.id`); empty for a goal ticked by hand.
    var metric: String = ""
    /// The amount a day, in the metric's unit.
    var target: Double = 0
    /// Any this many days a week; 0 when it's scheduled by date or weekday.
    var timesPerWeek: Int = 0
    /// Minutes after midnight for its reminder; -1 for none.
    var reminderMinutes: Int = -1
    /// Never shown to friends, whatever the sharing setting is.
    var hiddenFromFriends: Bool = false

    init(title: String, icon: String, start: Date, end: Date? = nil, weekdays: [Int] = [],
         metric: String = "", target: Double = 0, timesPerWeek: Int = 0) {
        let cal = Calendar.current
        self.title = title
        self.icon = icon
        self.start = cal.startOfDay(for: start)
        self.end = end.map { cal.startOfDay(for: $0) }
        self.weekdays = weekdays.sorted()
        self.metric = metric
        self.target = target
        self.timesPerWeek = timesPerWeek
    }

    var isOneOff: Bool { end == start }
    /// Any N days a week, rather than set days.
    var isFlexible: Bool { timesPerWeek > 0 }
    /// Ticks itself off from the log.
    var isAutomatic: Bool { !metric.isEmpty && target > 0 }

    func isDue(on day: Date) -> Bool {
        let cal = Calendar.current
        let d = cal.startOfDay(for: day)
        // Days are kept as midnight where they were saved. In another time zone that's a few hours off this one's
        // midnight, so days are compared to the nearest one rather than to the second.
        guard Self.days(from: start, to: d) >= 0 else { return false }
        if let end, Self.days(from: end, to: d) > 0 { return false }
        return weekdays.isEmpty || weekdays.contains(cal.component(.weekday, from: d))
    }

    func isDone(on day: Date) -> Bool {
        let d = Calendar.current.startOfDay(for: day)
        return doneDays.contains { Self.days(from: $0, to: d) == 0 }
    }

    func toggle(on day: Date) {
        let d = Calendar.current.startOfDay(for: day)
        if isDone(on: d) { doneDays.removeAll { Self.days(from: $0, to: d) == 0 } } else { doneDays.append(d) }
    }

    /// Whole days between two midnights, which may be in different time zones or either side of a clock change.
    private static func days(from a: Date, to b: Date) -> Int { Int((b.timeIntervalSince(a) / 86_400).rounded()) }

    /// "Once · Fri, Nov 6", "Every day", "Mon, Thu", "3 days a week", with "until …" when it ends.
    var scheduleText: String {
        if isOneOff { return "Once · " + start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
        let days: String
        if isFlexible {
            days = timesPerWeek == 1 ? "Once a week" : "\(timesPerWeek) days a week"
        } else if weekdays.isEmpty || weekdays.count == 7 {
            days = "Every day"
        } else {
            let symbols = Calendar.current.shortWeekdaySymbols
            let order = (0..<7).map { (Calendar.current.firstWeekday - 1 + $0) % 7 + 1 }
            days = order.filter(weekdays.contains).map { symbols[$0 - 1] }.joined(separator: ", ")
        }
        guard let end else { return days }
        return days + " · until " + end.formatted(.dateTime.month(.abbreviated).day())
    }
}
