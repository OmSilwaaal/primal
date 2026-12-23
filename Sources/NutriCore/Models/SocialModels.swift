import Foundation

enum MealVisibility: String, Codable, CaseIterable, Identifiable {
    case everyone, friends, nobody
    var id: String { rawValue }
    var title: String {
        switch self {
        case .everyone: return "Everyone"
        case .friends: return "Friends only"
        case .nobody: return "Nobody"
        }
    }
}

enum GoalVisibility: String, Codable { case friends, nobody }

/// Full profile row (the owner's own, or a friend's / public one).
struct PublicProfile: Codable, Identifiable, Equatable {
    var userId: UUID
    var username: String
    var displayName: String
    var bio: String
    var avatarUrl: String?
    var isPrivate: Bool
    var mealVisibility: MealVisibility
    /// Whether friends see the goals they meet. Nil on a server that doesn't know about goals yet (and then left out
    /// of what's sent).
    var goalVisibility: GoalVisibility?

    var id: UUID { userId }
    var name: String { displayName.isEmpty ? "@\(username)" : displayName }
    var sharesMeals: Bool { mealVisibility != .nobody }
    var sharesGoals: Bool { goalVisibility == .friends }

    enum CodingKeys: String, CodingKey {
        case userId = "user_id", username, bio
        case goalVisibility = "goal_visibility"
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case isPrivate = "is_private"
        case mealVisibility = "meal_visibility"
    }
}

/// Minimal card that search/RPC returns, safe to show for private profiles.
struct BasicProfile: Codable, Identifiable, Equatable, Hashable {
    var userId: UUID
    var username: String
    var displayName: String
    var avatarUrl: String?
    var isPrivate: Bool

    var id: UUID { userId }
    var name: String { displayName.isEmpty ? "@\(username)" : displayName }

    enum CodingKeys: String, CodingKey {
        case userId = "user_id", username
        case displayName = "display_name"
        case avatarUrl = "avatar_url"
        case isPrivate = "is_private"
    }
}

struct Friendship: Codable, Identifiable, Equatable {
    var id: UUID
    var requesterId: UUID
    var addresseeId: UUID
    var status: String

    enum CodingKeys: String, CodingKey {
        case id, status
        case requesterId = "requester_id"
        case addresseeId = "addressee_id"
    }

    func other(than me: UUID) -> UUID { requesterId == me ? addresseeId : requesterId }
}

struct FriendRequest: Identifiable {
    let friendship: Friendship
    let profile: BasicProfile
    var id: UUID { friendship.id }
}

/// Something a friend ate, as others see it: its name and when. Never calories, macros or amounts.
struct SharedMeal: Codable, Identifiable, Equatable {
    var id: UUID
    var userId: UUID
    var foodName: String
    var eatenAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case foodName = "food_name"
        case eatenAt = "eaten_at"
    }

    init(id: UUID, userId: UUID, foodName: String, eatenAt: Date) {
        self.id = id; self.userId = userId; self.foodName = foodName; self.eatenAt = eatenAt
    }

    init(_ meal: MealEntry, userId: UUID) {
        self.init(id: meal.id, userId: userId, foodName: meal.foodName, eatenAt: meal.date)
    }
}

/// A goal someone met on a day: its name and icon, never the amount.
struct SharedGoal: Codable, Identifiable, Equatable {
    var userId: UUID
    var goalId: UUID
    /// "yyyy-MM-dd", the day where they are.
    var day: String
    var title: String
    var icon: String

    var id: String { goalId.uuidString + day }

    enum CodingKeys: String, CodingKey {
        case title, icon, day
        case userId = "user_id"
        case goalId = "goal_id"
    }

    static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// The goals met this week that may be shared.
    static func met(_ goals: [Goal], log: GoalLog, userId: UUID, now: Date = .now) -> [SharedGoal] {
        let today = Calendar.current.startOfDay(for: now)
        return log.week(of: today).filter { $0 <= today }.flatMap { day in
            goals.filter { !$0.hiddenFromFriends && $0.isDue(on: day) && log.isDone($0, on: day) }.compactMap { goal in
                let title = String(SocialRules.plain(goal.title).prefix(80))
                return title.isEmpty ? nil : SharedGoal(userId: userId, goalId: goal.id, day: dayFormat.string(from: day),
                                                        title: title, icon: goal.icon)
            }
        }
    }
}

/// What the reader of a sent meal can answer with.
enum MealReaction: String, Codable, CaseIterable, Identifiable {
    case love, nice, want
    var id: Self { self }
    var icon: String {
        switch self {
        case .love: "heart"
        case .nice: "hand.thumbsup"
        case .want: "fork.knife"
        }
    }
    var title: String {
        switch self {
        case .love: "Love it"
        case .nice: "Nice"
        case .want: "Save me some"
        }
    }
}

/// A meal one friend sent another: the foods, a short note, and the reader's reaction.
struct SentMeal: Codable, Identifiable, Equatable {
    var id: UUID
    var senderId: UUID
    var recipientId: UUID
    /// "Scrambled eggs, sourdough toast".
    var foods: String
    var note: String
    var createdAt: Date
    var seenAt: Date?
    var reaction: MealReaction?

    enum CodingKeys: String, CodingKey {
        case id, foods, note, reaction
        case senderId = "sender_id"
        case recipientId = "recipient_id"
        case createdAt = "created_at"
        case seenAt = "seen_at"
    }

    func other(than me: UUID) -> UUID { senderId == me ? recipientId : senderId }

    static let maxFoods = 400, maxNote = 160
    static let columns = "id, sender_id, recipient_id, foods, note, created_at, seen_at, reaction"
}

/// Today, for a friend who shares it: what they ate and the goals they met.
struct FriendDay: Equatable {
    var foods: [String] = []
    var goals: [String] = []

    /// "Oatmeal, latte +2" (the newest last, as eaten).
    var foodsText: String? {
        guard !foods.isEmpty else { return nil }
        let names = foods.map { $0.components(separatedBy: ",").first ?? $0 }
        return names.prefix(2).joined(separator: ", ") + (names.count > 2 ? " +\(names.count - 2)" : "")
    }
    var goalsText: String? {
        switch goals.count {
        case 0: nil
        case 1: goals[0]
        default: "\(goals.count) goals done"
        }
    }
}
