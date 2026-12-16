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

/// Full profile row (the owner's own, or a friend's / public one).
struct PublicProfile: Codable, Identifiable, Equatable {
    var userId: UUID
    var username: String
    var displayName: String
    var bio: String
    var avatarUrl: String?
    var isPrivate: Bool
    var mealVisibility: MealVisibility

    var id: UUID { userId }
    var name: String { displayName.isEmpty ? "@\(username)" : displayName }

    enum CodingKeys: String, CodingKey {
        case userId = "user_id", username, bio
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

struct SharedMeal: Codable, Identifiable, Equatable {
    var id: UUID
    var userId: UUID
    var foodName: String
    var calories: Double
    var protein: Double
    var carbohydrates: Double
    var totalFat: Double
    var servingSize: Double
    var source: String
    var eatenAt: Date

    enum CodingKeys: String, CodingKey {
        case id, calories, protein, carbohydrates, source
        case userId = "user_id"
        case foodName = "food_name"
        case totalFat = "total_fat"
        case servingSize = "serving_size"
        case eatenAt = "eaten_at"
    }

    init(_ meal: MealEntry, userId: UUID) {
        id = meal.id
        self.userId = userId
        foodName = meal.foodName
        calories = meal.calories
        protein = meal.protein
        carbohydrates = meal.carbohydrates
        totalFat = meal.totalFat
        servingSize = meal.servingSize
        source = meal.source
        eatenAt = meal.date
    }
}

/// One day of a friend's eating.
struct DaySummary {
    let meals: [SharedMeal]
    var calories: Double { meals.reduce(0) { $0 + $1.calories } }
    var protein: Double { meals.reduce(0) { $0 + $1.protein } }
    var carbs: Double { meals.reduce(0) { $0 + $1.carbohydrates } }
    var fat: Double { meals.reduce(0) { $0 + $1.totalFat } }
}

/// One finished week's trophy (Monday to Sunday), as friends see it. The server works out the tier from the score,
/// with the same steps as the daily brief (bronze 40, silver 60, gold 75, diamond 90).
struct WeeklyTrophy: Codable, Identifiable, Equatable {
    var userId: UUID
    /// The week's Monday, "yyyy-MM-dd".
    var weekStart: String
    var score: Int
    var loggedDays: Int
    var tier: Int

    var id: String { "\(userId.uuidString)-\(weekStart)" }
    var award: AwardTier { AwardTier(rawValue: tier) ?? .none }
    var monday: Date? { Self.dayFormat.date(from: weekStart) }

    enum CodingKeys: String, CodingKey {
        case userId = "user_id", score, tier
        case weekStart = "week_start"
        case loggedDays = "logged_days"
    }

    /// What the app sends: never the tier, which is the server's to work out.
    struct Upload: Encodable {
        let user_id: UUID
        let week_start: String
        let score: Int
        let logged_days: Int
    }

    static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// The tier the server will give a score (kept in step with `20261216000000_trophies.sql`).
    static func tier(forScore score: Int) -> AwardTier {
        switch score {
        case 90...: .diamond
        case 75..<90: .gold
        case 60..<75: .silver
        case 40..<60: .bronze
        default: .none
        }
    }

    /// The finished weeks to publish: up to `count` Monday-to-Sunday weeks before this one that have anything
    /// logged, each scored exactly as the daily brief scores a week.
    static func finishedWeeks(meals: [MealEntry], goals: NutrientGoals, userId: UUID, count: Int = 8,
                              now: Date = .now) -> [Upload] {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = .current
        guard let thisMonday = cal.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        return (1...count).compactMap { back -> Upload? in
            guard let monday = cal.date(byAdding: .day, value: -7 * back, to: thisMonday),
                  let sunday = cal.date(byAdding: .day, value: 6, to: monday) else { return nil }
            let week = WeekReview.make(meals: meals, goals: goals, ending: sunday)
            guard !week.isEmpty else { return nil }
            return Upload(user_id: userId, week_start: dayFormat.string(from: monday),
                          score: max(0, min(100, week.score)), logged_days: week.loggedDays)
        }
    }
}
