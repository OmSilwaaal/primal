import Foundation

/// Fetches opening hours from places' own websites, straight from the phone: a few at a time, without cookies, and
/// not in Low Data Mode. Kept on the phone for two days, as sites put holiday hours up only that week.
actor PlaceHoursLoader {
    static let shared = PlaceHoursLoader()

    struct Place: Sendable {
        let key: String
        let site: URL
        var street: String?
        /// A market can be open one day a week.
        var market = false
    }

    private struct Saved: Codable { let at: Date, hours: PlaceHours? }
    private static let keep: TimeInterval = 2 * 86_400
    private static let file = URL.cachesDirectory.appending(path: "place-hours.json")
    private var saved: [String: Saved] = (try? JSONDecoder().decode([String: Saved].self, from: Data(contentsOf: file))) ?? [:]

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.urlCache = nil
        c.timeoutIntervalForRequest = 8
        c.timeoutIntervalForResource = 12
        c.allowsConstrainedNetworkAccess = false
        return URLSession(configuration: c)
    }()

    /// Hours as they come in, in small groups so the map isn't redrawn for each.
    nonisolated func hours(for places: [Place]) -> AsyncStream<[String: PlaceHours]> {
        AsyncStream { out in
            let work = Task {
                let known = await self.known(places)
                if !known.hours.isEmpty { out.yield(known.hours) }
                var group: [String: PlaceHours] = [:]
                await withTaskGroup(of: (String, PlaceHours?).self) { tasks in
                    var left = known.missing[...]
                    func next() {
                        guard !Task.isCancelled, let p = left.popFirst() else { return }
                        tasks.addTask { (p.key, await self.load(p)) }
                    }
                    for _ in 0..<6 { next() }
                    for await (key, hours) in tasks {
                        if let hours { group[key] = hours }
                        if group.count >= 4 { out.yield(group); group = [:] }
                        next()
                    }
                }
                if !group.isEmpty { out.yield(group) }
                await self.write()
                out.finish()
            }
            out.onTermination = { _ in work.cancel() }
        }
    }

    func clear() {
        saved = [:]
        try? FileManager.default.removeItem(at: Self.file)
    }

    private func known(_ places: [Place]) -> (hours: [String: PlaceHours], missing: [Place]) {
        saved = saved.filter { Date.now.timeIntervalSince($0.value.at) < Self.keep }
        return (saved.compactMapValues(\.hours).filter { k in places.contains { $0.key == k.key } }, places.filter { saved[$0.key] == nil })
    }

    private func write() {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: Self.file, options: .atomic)
    }

    private func load(_ place: Place) async -> PlaceHours? {
        // A page that couldn't be reached is tried again next time; one without hours isn't.
        guard let site = Self.site(place.site), let page = await fetch(site) else { return nil }
        var hours = await Self.read(page.html, place)
        if hours == nil, !Task.isCancelled, let more = Self.hoursPage(in: page.html, of: page.url), let second = await fetch(more) {
            hours = await Self.read(second.html, place)
        }
        guard !Task.isCancelled else { return nil }
        saved[place.key] = Saved(at: .now, hours: hours)
        return hours
    }

    /// Off the actor, so several pages are read at once.
    private nonisolated static func read(_ html: String, _ place: Place) async -> PlaceHours? {
        PlaceHours.read(html: html, street: place.street, fewDays: place.market)
    }

    private nonisolated func fetch(_ url: URL) async -> (html: String, url: URL)? {
        guard let (data, response) = try? await session.data(from: url), let http = response as? HTTPURLResponse, http.statusCode == 200,
              data.count < 3_000_000, (http.mimeType ?? "text/html").contains("html") else { return nil }
        return (String(decoding: data, as: UTF8.self), http.url ?? url)
    }

    /// The place's site over a secure connection; nil for social pages, which need an account to read.
    static func site(_ url: URL) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = parts.host?.lowercased(),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              !["facebook.com", "instagram.com", "twitter.com", "x.com", "yelp.com", "linktr.ee"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
        parts.scheme = "https"
        return parts.url
    }

    /// The page on the same site most likely to have the hours: "Hours", else "Visit", else "Contact".
    static func hoursPage(in html: String, of page: URL) -> URL? {
        guard let regex = try? NSRegularExpression(pattern: #"href\s*=\s*["']([^"'#?]{2,200})"#, options: .caseInsensitive) else { return nil }
        let ns = html as NSString
        let links = regex.matches(in: html, range: NSRange(location: 0, length: ns.length)).compactMap {
            URL(string: ns.substring(with: $0.range(at: 1)), relativeTo: page)?.absoluteURL
        }.filter { $0.host() == page.host() && $0.scheme == "https" && $0.path() != page.path() && ["", "html", "php"].contains($0.pathExtension) }
        for word in ["hours", "visit", "contact"] {
            if let found = links.filter({ $0.lastPathComponent.lowercased().contains(word) }).min(by: { $0.path().count < $1.path().count }) { return found }
        }
        return nil
    }
}
