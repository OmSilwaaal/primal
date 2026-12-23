import Foundation

/// When a place is open, in its own local time. Apple Maps doesn't share opening hours with apps, so they're read from
/// what the place publishes on its own website: the machine-readable hours made for search engines, or else hours
/// written out plainly. Anything unclear (two different sets, a season, a list of branches) is left as unknown: a pin
/// that says nothing is better than one that sends someone to a locked door.
struct PlaceHours: Codable, Equatable, Sendable {
    /// Minutes from midnight; `close` is past 1440 when it's open into the next day.
    struct Span: Codable, Hashable, Sendable { var open: Int, close: Int }

    /// By weekday, 1 (Sunday) to 7. An empty list is a day it says it's closed; a missing day wasn't mentioned.
    var days: [Int: [Span]]

    enum Status: Equatable, Sendable {
        case open(until: Date?)      // nil: round the clock
        case closed(opens: Date?)
        case unknown
    }

    func status(at now: Date = .now, in zone: TimeZone = .current) -> Status {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        guard !Self.isBigHoliday(now, cal) else { return .unknown }
        let today = cal.startOfDay(for: now)
        func day(_ offset: Int) -> (start: Date, spans: [Span]?) {
            let d = cal.date(byAdding: .day, value: offset, to: today) ?? today
            return (d, days[cal.component(.weekday, from: d)])
        }
        func time(_ minutes: Int, _ start: Date) -> Date {
            // By the clock, so it's right on the days it changes.
            let d = cal.date(byAdding: .day, value: minutes / 1440, to: start) ?? start
            return cal.date(bySettingHour: minutes % 1440 / 60, minute: minutes % 60, second: 0, of: d) ?? d
        }
        if days.count == 7, days.values.allSatisfy({ $0 == [Span(open: 0, close: 1440)] }) { return .open(until: nil) }
        for offset in [-1, 0] {
            let (start, spans) = day(offset)
            for s in spans ?? [] where time(s.open, start) <= now && now < time(s.close, start) { return .open(until: time(s.close, start)) }
        }
        guard day(0).spans != nil else { return .unknown }
        for offset in 0...7 {
            let (start, spans) = day(offset)
            guard let spans else { return .closed(opens: nil) }
            if let next = spans.map({ time($0.open, start) }).filter({ $0 > now }).min() {
                return Self.isBigHoliday(next, cal) ? .closed(opens: nil) : .closed(opens: next)
            }
        }
        return .closed(opens: nil)
    }

    /// Days most shops keep other hours than the usual ones.
    static func isBigHoliday(_ date: Date, _ cal: Calendar) -> Bool {
        let c = cal.dateComponents([.month, .day, .weekday], from: date)
        switch (c.month, c.day) {
        case (1, 1), (12, 25): return true
        case (11, let d?): return c.weekday == 5 && (22...28).contains(d) && cal.timeZone.identifier.hasPrefix("America/")
        default: return false
        }
    }
}

// MARK: - Reading them from a page

extension PlaceHours {
    /// The hours on a page, or nil when there are none or they can't be trusted. `street` is the place's house number,
    /// to pick it out of a list of branches. `fewDays`: a market, which may well open only one day a week; a shop that
    /// seems to is more likely an event on its page.
    static func read(html: String, street: String? = nil, fewDays: Bool = false, now: Date = .now) -> PlaceHours? {
        guard let hours = structured(html, street: street, now: now) ?? written(html) else { return nil }
        let open = hours.days.values.filter { !$0.isEmpty }
        guard fewDays || open.count >= 3 else { return nil }
        // Round the clock all week is what a site says when nobody filled it in.
        return open.allSatisfy { $0 == [Span(open: 0, close: 1440)] } ? nil : hours
    }

    // MARK: Made for search engines (schema.org)

    private static func structured(_ html: String, street: String?, now: Date) -> PlaceHours? {
        var found: [(hours: PlaceHours, address: String)] = []
        for block in captures(#"<script[^>]*application/ld\+json[^>]*>(.*?)</script>"#, in: html) {
            guard let json = try? JSONSerialization.jsonObject(with: Data(block[1].utf8), options: [.fragmentsAllowed]) else { continue }
            walk(json) { object in
                guard let hours = hours(in: object, now: now), !found.contains(where: { $0.hours == hours }) else { return }
                let address = object["address"].map { a in
                    ((a as? [String: Any])?["streetAddress"] as? String) ?? (a as? String) ?? ""
                } ?? ""
                found.append((hours, address))
            }
        }
        if found.count > 1, let street, !street.isEmpty {
            found = found.filter { $0.address.split { !$0.isLetter && !$0.isNumber }.contains(Substring(street)) }
        }
        return found.count == 1 ? found[0].hours : nil
    }

    private static func walk(_ json: Any, _ visit: ([String: Any]) -> Void) {
        if let list = json as? [Any] { for x in list { walk(x, visit) } }
        else if let object = json as? [String: Any] { visit(object); for x in object.values { walk(x, visit) } }
    }

    private static func hours(in object: [String: Any], now: Date) -> PlaceHours? {
        var days: [Int: [Span]] = [:]
        if let raw = object["openingHoursSpecification"] {
            for spec in (raw as? [[String: Any]]) ?? [(raw as? [String: Any]) ?? [:]] {
                let today = String(ISO8601DateFormatter().string(from: now).prefix(10))
                if let from = spec["validFrom"] as? String, String(from.prefix(10)) > today { continue }
                if let to = spec["validThrough"] as? String, String(to.prefix(10)) < today { continue }
                // Dated entries are this week's exceptions, not the usual hours.
                if spec["validFrom"] != nil || spec["validThrough"] != nil { continue }
                let named = (spec["dayOfWeek"] as? [Any]) ?? [spec["dayOfWeek"] ?? spec["name"] ?? ""]
                let on = named.compactMap { ($0 as? String).flatMap(weekday) }
                guard let opens = (spec["opens"] as? String).flatMap(clock), let closes = (spec["closes"] as? String).flatMap(clock) else {
                    for d in on where days[d] == nil { days[d] = [] }
                    continue
                }
                for d in on { days[d, default: []] += span(opens, closes, sameMeansClosed: true).map { [$0] } ?? [] }
            }
        } else if let raw = object["openingHours"] {
            let text = ((raw as? [Any])?.compactMap { $0 as? String } ?? [raw as? String ?? ""]).joined(separator: ", ")
            for m in captures(#"((?:[A-Za-z]{2,9}\s*[-–,]?\s*)+)\s+(\d{1,2}:\d\d)\s*[-–]\s*(\d{1,2}:\d\d)"#, in: text) {
                guard let opens = clock(m[2]), let closes = clock(m[3]) else { continue }
                for d in weekdays(m[1]) { days[d, default: []] += span(opens, closes, sameMeansClosed: true).map { [$0] } ?? [] }
            }
        }
        guard days.values.contains(where: { !$0.isEmpty }) else { return nil }
        // By convention a day left out is a day it's closed.
        for d in 1...7 where days[d] == nil { days[d] = [] }
        // Open for an hour is a slip; that day isn't known.
        days = days.filter { $0.value.isEmpty || $0.value.contains { $0.close - $0.open >= 90 } }
        return PlaceHours(days: days.mapValues { Array(Set($0)).sorted { $0.open < $1.open } })
    }

    private static func clock(_ s: String) -> Int? {
        // "09:00", "09:00:00", "9:00 AM", sometimes with a date or zone round it.
        guard let m = captures(#"(?:^|T|\s)(\d{1,2}):(\d\d)(?::\d\d)?\s*([AaPp][Mm])?"#, in: s).first, var h = Int(m[1]), let min = Int(m[2]) else { return nil }
        if m[3].lowercased() == "pm", h < 12 { h += 12 }
        if m[3].lowercased() == "am", h == 12 { h = 0 }
        return h <= 24 && min < 60 ? h * 60 + min : nil
    }

    private static func span(_ open: Int, _ close: Int, sameMeansClosed: Bool = false) -> Span? {
        if open == close { return sameMeansClosed ? nil : Span(open: 0, close: 1440) }
        if open == 0, close >= 1439 { return Span(open: 0, close: 1440) }
        return Span(open: open, close: close > open ? close : close + 1440)
    }

    // MARK: Written out ("Tues–Sat 9am–6pm, Sunday closed")

    private static let dayName = #"(?:mon|tues?|wed(?:nes)?|thu(?:rs?)?|fri|sat(?:ur)?|sun)(?:day)?s?\b\.?"#
    private static let timeText = #"(?:\d{1,2}(?:[:.]\d\d)?\s*(?:[ap]\.?\s?m\b\.?)?|noon|midnight)"#
    private static let dash = #"\s*(?:-|–|—|to|til|till|until|through|thru)\s*"#
    /// Hours of something other than the shop.
    private static let notTheShop = ["happy hour", "brunch", "delivery", "deliveries", "pick up", "pickup", "pick-up", "phone", "call us", "customer service", "office",
                                     "kitchen", "tour", "class", "workshop", "event", "holiday", "christmas", "thanksgiving", "special hours", "summer", "winter", "spring",
                                     "autumn", "season", "january", "february", "march", "april", "june", "july", "august", "september", "october", "november",
                                     "december", "u-pick", "live music", "from may", "in may", "until may", "through may", "farmers market"]

    static func written(_ html: String) -> PlaceHours? {
        let text = plain(html)
        let ns = text as NSString
        let days = "(?:\(dayName)(?:\\s*(?:-|–|—|to|through|thru|&|and|,|/|\\+)+\\s*\(dayName))*|daily|every ?day|7 days(?: a week)?|seven days(?: a week)?)"
        let range = "\(timeText)\(dash)\(timeText)"
        guard let regex = try? NSRegularExpression(pattern: "\\b(\(days))[\\s:.,|()-]{0,8}(?:from |open )?(closed\\b|open 24 hours|24 hours|(\(range)(?:\\s*(?:,|&|and)\\s*\(range))*))",
                                                   options: .caseInsensitive) else { return nil }
        var found: [Int: [Span]] = [:]
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard matches.count <= 40 else { return nil }   // a calendar, or a chain's list of shops
        for m in matches {
            let around = ns.substring(with: NSRange(location: max(0, m.range.location - 60), length: min(60, m.range.location))).lowercased()
            let after = ns.substring(with: NSRange(location: NSMaxRange(m.range), length: min(40, ns.length - NSMaxRange(m.range)))).lowercased()
            // Served by the meal: it may be shut in between, or the other meal's hours are elsewhere.
            if ["lunch", "dinner", "breakfast"].contains(where: { around.suffix(25).contains($0) }) { return nil }
            if notTheShop.contains(where: { around.contains($0) || after.contains($0) }) { continue }
            let what = ns.substring(with: m.range(at: 2)).lowercased()
            var spans: [Span] = []
            if what.contains("24 hours") { spans = [Span(open: 0, close: 1440)] }
            else if what != "closed" {
                for r in captures("(\(timeText))\(dash)(\(timeText))", in: what) {
                    guard let s = written(from: r[1], to: r[2]) else { return nil }
                    spans.append(s)
                }
                if spans.isEmpty { continue }
            }
            for d in weekdays(ns.substring(with: m.range(at: 1))) {
                // The same hours again (a footer) are fine; different ones mean it isn't clear which are right.
                if let had = found[d], had != spans { return nil }
                found[d] = spans
            }
        }
        guard found.values.contains(where: { !$0.isEmpty }) else { return nil }
        // When most of the week is listed, a day that isn't named anywhere near is one it's shut. (Named, but not
        // understood, it stays unknown.)
        if found.count >= 5, let first = matches.first, let last = matches.last {
            let from = max(0, first.range.location - 200), to = min(ns.length, NSMaxRange(last.range) + 200)
            let named = weekdays(captures(dayName, in: ns.substring(with: NSRange(location: from, length: to - from))).map { $0[0] }.joined(separator: ", "))
            for d in 1...7 where found[d] == nil && !named.contains(d) { found[d] = [] }
        }
        return PlaceHours(days: found)
    }

    private static func written(from a: String, to b: String) -> Span? {
        func parse(_ s: String) -> (minutes: Int, half: Character?, exact: Bool)? {
            if s.contains("noon") { return (720, "p", true) }
            if s.contains("midnight") { return (1440, "a", true) }
            guard let m = captures(#"(\d{1,2})(?:[:.](\d\d))?\s*([ap])?"#, in: s).first, let h = Int(m[1]), h <= 24 else { return nil }
            let min = Int(m[2]) ?? 0
            guard min < 60 else { return nil }
            guard let half = m[3].first else { return (h * 60 + min, nil, !m[2].isEmpty) }
            guard (1...12).contains(h) else { return nil }
            return ((h % 12 + (half == "p" ? 12 : 0)) * 60 + min, half, true)
        }
        guard let from = parse(a), let to = parse(b) else { return nil }
        var open = from.minutes, close = to.minutes
        switch (from.half, to.half) {
        case (nil, nil):
            // "09:00–17:30" is a 24-hour clock; "9–5" or "9:00–5:00" is a guess.
            guard from.exact, to.exact, close > open, close > 780 else { return nil }
        case (nil, let half?):
            // "9–5pm", "1–5pm": the same half of the day unless that runs backwards.
            guard open <= 780 else { return nil }
            let same = open % 720 + (half == "p" ? 720 : 0)
            open = same < close ? same : open % 720
        case (_?, nil): return nil
        default: break
        }
        if open == 1440 { open = 0 }
        guard let s = span(open, close), s.close - s.open >= 60, s.close - s.open <= 1440 else { return nil }
        close = s.close
        return Span(open: s.open, close: close)
    }

    // MARK: Pieces

    private static func weekday(_ s: String) -> Int? {
        let t = (s.split(separator: "/").last.map(String.init) ?? s).trimmingCharacters(in: .whitespaces).lowercased().prefix(2)
        return ["su", "mo", "tu", "we", "th", "fr", "sa"].firstIndex(of: String(t)).map { $0 + 1 }
    }

    /// "Mon–Wed, Sat" → 2, 3, 4, 7.
    static func weekdays(_ s: String) -> Set<Int> {
        let lower = s.lowercased()
        if lower.contains("daily") || lower.contains("every") || lower.contains("days") && !lower.contains("sdays") && lower.contains("7 ") || lower.contains("seven") { return Set(1...7) }
        var out: Set<Int> = [], last: Int?, ranged = false
        for m in captures(#"([a-z]+)|([-–—])"#, in: lower) {
            if !m[2].isEmpty || ["to", "through", "thru"].contains(m[1]) { ranged = true; continue }
            guard m[1] != "and", let d = weekday(m[1]) else { continue }
            if ranged, let last { var x = last; while x != d { x = x % 7 + 1; out.insert(x) } }
            out.insert(d)
            last = d; ranged = false
        }
        return out
    }

    /// The words on a page, without its code, with the few entities hours are written with.
    private static func plain(_ html: String) -> String {
        var s = html.replacingOccurrences(of: #"(?is)<(script|style|noscript|template)\b.*?</\1>|<!--.*?-->"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]{0,2000}>"#, with: " ", options: .regularExpression)
        for (entity, character) in ["&nbsp;": " ", "&#160;": " ", "&ndash;": "–", "&#8211;": "–", "&mdash;": "–", "&#8212;": "–", "&amp;": "&", "&#038;": "&", "&#38;": "&",
                                    "\u{00a0}": " ", "\u{202f}": " ", "\u{2009}": " ", "\u{200b}": "", "\u{200d}": "", "\u{feff}": "", "−": "-"] {
            s = s.replacingOccurrences(of: entity, with: character)
        }
        return s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func captures(_ pattern: String, in text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
        }
    }
}
