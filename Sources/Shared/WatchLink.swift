import Foundation

/// What the phone and the watch say to each other. The phone sends today's numbers and a few recent foods; the watch
/// sends back what was tapped, and the phone does the logging, so there is only ever one log.
struct WatchFood: Codable, Equatable, Identifiable {
    /// The logged meal it repeats.
    var id: UUID
    var name: String
    var amount: String
    var kcal: Double
}

struct WatchState: Codable, Equatable {
    var today: WidgetSnapshot
    var foods: [WatchFood]

    private static let key = "state"
    var message: [String: Any] { (try? JSONEncoder().encode(self)).map { [Self.key: $0] } ?? [:] }
    init(today: WidgetSnapshot, foods: [WatchFood]) { self.today = today; self.foods = foods }
    init?(message: [String: Any]) {
        guard let d = message[Self.key] as? Data, let s = try? JSONDecoder().decode(WatchState.self, from: d) else { return nil }
        self = s
    }
}

/// One tap on the watch. Delivered even when the phone is out of reach at the time, so it carries its own time, and an
/// id so a repeat delivery isn't logged twice.
struct WatchAction: Codable, Equatable {
    enum Kind: Codable, Equatable { case water(ml: Double), food(UUID) }
    var id = UUID()
    var at = Date()
    var kind: Kind

    private static let key = "action"
    var message: [String: Any] { (try? JSONEncoder().encode(self)).map { [Self.key: $0] } ?? [:] }
    init(_ kind: Kind, at: Date = .now) { self.kind = kind; self.at = at }
    init?(message: [String: Any]) {
        guard let d = message[Self.key] as? Data, let a = try? JSONDecoder().decode(WatchAction.self, from: d) else { return nil }
        self = a
    }
}
