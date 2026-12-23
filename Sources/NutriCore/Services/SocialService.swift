import Foundation
import Supabase
import UIKit

/// Profile, friends, and what friends choose to share: the foods they ate, the goals they met, and meals they send each
/// other. Backed by Supabase (see supabase/migrations). No scores, calories or rankings are ever shared.
@MainActor
final class SocialService: ObservableObject {
    static let shared = SocialService()
    private init() {}

    @Published private(set) var myProfile: PublicProfile?
    @Published private(set) var friends: [BasicProfile] = []
    @Published private(set) var incoming: [FriendRequest] = []
    @Published private(set) var outgoing: [FriendRequest] = []
    /// Today, for each friend who shares it.
    @Published private(set) var friendDays: [UUID: FriendDay] = [:]
    /// Meals sent to me and by me over the last month, newest first.
    @Published private(set) var sentMeals: [SentMeal] = []
    /// The server can send meals and share goals (`20261223000000_sharing.sql`). Until it can, neither is offered.
    @Published private(set) var canSend = false
    @Published private(set) var isLoading = false
    /// People I've blocked (hidden from me everywhere; I'm hidden from them).
    @Published private(set) var blocked: Set<UUID> = []
    @Published var errorMessage: String?
    /// The server has the friends rules this app needs (the security fixes). Until it does, nothing is read or sent: no
    /// profile, no meals.
    @Published private(set) var serverReady = false
    /// The check above has run at least once (so the screen doesn't flash "not ready" before it has).
    @Published private(set) var serverChecked = false

    private var friendships: [Friendship] = []
    /// Meals handed over before the profile had loaded: shared once it has.
    private var pendingSync: [MealEntry]?
    /// This week's met goals as last handed over, and as last sent.
    private var metGoals: [SharedGoal]?
    private var sentGoals: [SharedGoal]?

    /// The signed-in account. A guest's anonymous session (made for AI) isn't an account, so it isn't social.
    static var isDemo: Bool {
        #if DEBUG
        demo != nil
        #else
        false
        #endif
    }

    var myId: UUID? {
        #if DEBUG
        if let demo = Self.demo { return demo.me }
        #endif
        guard let user = supabase.auth.currentUser, !user.isAnonymous else { return nil }
        return user.id
    }

    // MARK: - Bootstrap

    /// Loads (or creates) the signed-in user's profile and their friend graph. Off, nothing is read from or sent to
    /// the social backend. Needs `20261207000000_hardening.sql` and
    /// `20261216000000_trophies.sql` live on the server.
    ///
    /// Off for this release: friends come back in the next update. Turning this on brings back everything (the Friends
    /// card and pages, sending meals, sharing goals, and their settings). `-demoFriends` still shows them, for tests.
    static var isEnabled: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-demoFriends")
        #else
        false
        #endif
    }

    func bootstrap() async {
        #if DEBUG
        if Self.demo != nil { return }
        #endif
        guard Self.isEnabled, myId != nil else { reset(); return }
        guard await checkServer() else { return }
        await loadMyProfile()
        await refreshFriends()
        if let pending = pendingSync, myProfile != nil {
            pendingSync = nil
            await sync(meals: pending)
        }
    }

    /// Whether the server has `weekly_trophies` (which comes with, and after, the security fixes). A missing table
    /// or no connection both mean wait: never share anything with a server that lacks the rules.
    private func checkServer() async -> Bool {
        if serverReady && canSend { return true }
        do {
            try await supabase.from("weekly_trophies").select("week_start", head: true).limit(1).execute()
            serverReady = true
        } catch {
            print("Friends not ready on the server: \(error)")
            serverReady = false
        }
        serverChecked = true
        if serverReady {
            canSend = (try? await supabase.from("sent_meals").select("id", head: true).limit(1).execute()) != nil
        }
        return serverReady
    }

    /// Launch: catches up shared meals and goals. Waits for the profile if it isn't loaded yet.
    func sync(meals: [MealEntry]) async {
        guard Self.isEnabled, myId != nil else { return }
        guard myProfile != nil else { pendingSync = meals; return }
        await retryRemovals()
        await backfill(meals)
        await sendGoals()
    }

    func reset() {
        myProfile = nil
        friends = []
        incoming = []
        outgoing = []
        friendDays = [:]
        sentMeals = []
        metGoals = nil
        sentGoals = nil
        friendships = []
        blocked = []
        pendingSync = nil
        errorMessage = nil
    }

    private func loadMyProfile() async {
        guard let me = myId else { return }
        do {
            let rows: [PublicProfile] = try await supabase.from("public_profiles")
                .select().eq("user_id", value: me.uuidString).limit(1).execute().value
            if let existing = rows.first {
                myProfile = existing
            } else {
                myProfile = try await createProfile(for: me)
            }
            syncLocalName()
        } catch {
            errorMessage = "Couldn't load your profile."
            print("loadMyProfile: \(error)")
        }
    }

    private func createProfile(for me: UUID) async throws -> PublicProfile {
        let user = supabase.auth.currentUser
        let meta = user?.userMetadata
        let fullName = meta?["full_name"]?.stringValue ?? meta?["name"]?.stringValue ?? ""
        // Never from the email address: a username is public. Plain letters and digits only, which is all the server takes.
        let base = String(fullName.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
            .lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(14))
        var stem = base.count >= 3 ? base : "user"

        // Usernames are unique; retry with a different suffix on collision.
        for _ in 0..<5 {
            let candidate = PublicProfile(
                userId: me, username: "\(stem)\(Int.random(in: 1000...9999))", displayName: fullName,
                bio: "", avatarUrl: nil, isPrivate: true,
                mealVisibility: .nobody) // sharing is something people turn on
            do {
                try await supabase.from("public_profiles").insert(candidate).execute()
                return candidate
            } catch {
                // A name the server won't have (reserved, or caught by the word filter): a plain one instead.
                if Self.isCheckViolation(error), stem != "user" { stem = "user"; continue }
                if !Self.isUniqueViolation(error) { throw error }
            }
        }
        throw NSError(domain: "Social", code: 1, userInfo: [NSLocalizedDescriptionKey: "Couldn't pick a username."])
    }

    /// Keeps the on-device profile name in step with the account name.
    private func syncLocalName() {
        UserDefaults.standard.set(myProfile?.displayName ?? "", forKey: "accountDisplayName")
    }

    // MARK: - Editing my profile

    struct ProfileEdit {
        var displayName: String
        var username: String
        var bio: String
        var isPrivate: Bool
        var mealVisibility: MealVisibility
        /// Nil leaves it as it is.
        var goalVisibility: GoalVisibility? = nil
    }

    /// Returns an error message, or nil on success.
    @discardableResult
    func saveProfile(_ edit: ProfileEdit) async -> String? {
        guard var profile = myProfile else { return "Profile not loaded." }
        let username = edit.username.lowercased().trimmingCharacters(in: .whitespaces)
        guard username.range(of: "^[a-z0-9_]{3,20}$", options: .regularExpression) != nil else {
            return "Username must be 3–20 letters, numbers or underscores."
        }
        let displayName = SocialRules.plain(edit.displayName)
        guard displayName.count <= SocialRules.maxDisplayName else {
            return "Name must be \(SocialRules.maxDisplayName) characters or fewer."
        }
        let previousVisibility = profile.mealVisibility
        profile.username = username
        profile.displayName = displayName
        profile.bio = String(SocialRules.plain(edit.bio).prefix(SocialRules.maxBio))
        profile.isPrivate = edit.isPrivate
        profile.mealVisibility = edit.mealVisibility
        let sharedGoals = profile.sharesGoals
        if canSend, let goals = edit.goalVisibility { profile.goalVisibility = goals }

        if Self.isDemo { myProfile = profile; return nil }
        do {
            try await supabase.from("public_profiles").update(profile).eq("user_id", value: profile.userId.uuidString).execute()
            myProfile = profile
            syncLocalName()
            if sharedGoals && !profile.sharesGoals {
                sentGoals = nil
                if await !purgeSharedGoals() { UserDefaults.standard.set(true, forKey: Self.goalPurgeKey) }
            } else if !sharedGoals && profile.sharesGoals {
                await sendGoals()
            }
            if edit.mealVisibility == .nobody && previousVisibility != .nobody {
                guard await purgeSharedMeals() else {
                    UserDefaults.standard.set(true, forKey: Self.purgeKey)
                    return "Saved, but meals you already shared couldn't be removed yet. Avalon will try again next time it opens."
                }
            }
            return nil
        } catch {
            if Self.isUniqueViolation(error) { return "That username is taken." }
            if Self.isCheckViolation(error) { return "That name, username or bio isn't allowed. Try something else." }
            return "Couldn't save changes. Try again."
        }
    }

    func uploadAvatar(_ image: UIImage) async -> String? {
        guard let me = myId, var profile = myProfile else { return "Not signed in." }
        // Square-crop and shrink: avatars are shown small, so don't store a 12 MP photo.
        guard let data = Self.avatarJPEG(from: image) else { return "Couldn't read that image." }
        // Lowercase: the storage rule compares the folder with the account id as Postgres writes it.
        let path = "\(me.uuidString.lowercased())/avatar.jpg"
        do {
            try await supabase.storage.from("avatars")
                .upload(path, data: data, options: FileOptions(cacheControl: "3600", contentType: "image/jpeg", upsert: true))
            let base = try supabase.storage.from("avatars").getPublicURL(path: path)
            // Query string busts AsyncImage/URLCache so the new picture shows immediately.
            profile.avatarUrl = "\(base.absoluteString)?v=\(Int(Date().timeIntervalSince1970))"
            try await supabase.from("public_profiles").update(profile).eq("user_id", value: me.uuidString).execute()
            myProfile = profile
            return nil
        } catch {
            print("uploadAvatar: \(error)")
            return "Couldn't upload your photo."
        }
    }

    func removeAvatar() async {
        guard let me = myId, var profile = myProfile else { return }
        _ = try? await supabase.storage.from("avatars").remove(paths: ["\(me.uuidString.lowercased())/avatar.jpg"])
        profile.avatarUrl = nil
        if (try? await supabase.from("public_profiles").update(profile).eq("user_id", value: me.uuidString).execute()) != nil {
            myProfile = profile
        }
    }

    private static func avatarJPEG(from image: UIImage) -> Data? {
        let side = min(image.size.width, image.size.height)
        let target = CGSize(width: 512, height: 512)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let scale = target.width / side
        let drawSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let rendered = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(x: (target.width - drawSize.width) / 2,
                                  y: (target.height - drawSize.height) / 2,
                                  width: drawSize.width, height: drawSize.height))
        }
        return rendered.jpegData(compressionQuality: 0.8)
    }

    // MARK: - Friends

    func refreshFriends() async {
        #if DEBUG
        if let demo = Self.demo { apply(demo); return }
        #endif
        guard let me = myId, await checkServer() else { return }
        if myProfile == nil { await loadMyProfile() }
        isLoading = true
        defer { isLoading = false }
        do {
            let rows: [Friendship] = try await supabase.from("friendships")
                .select().or("requester_id.eq.\(me.uuidString),addressee_id.eq.\(me.uuidString)")
                .execute().value
            friendships = rows
            struct Block: Decodable { let blocked_id: UUID }
            let blocks: [Block] = (try? await supabase.from("blocks").select("blocked_id").execute().value) ?? []
            blocked = Set(blocks.map(\.blocked_id))

            let otherIds = rows.map { $0.other(than: me) }
            let cards = try await basicProfiles(otherIds)
            let byId = Dictionary(uniqueKeysWithValues: cards.map { ($0.userId, $0) })

            friends = rows.filter { $0.status == "accepted" }
                .compactMap { byId[$0.other(than: me)] }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            incoming = rows.filter { $0.status == "pending" && $0.addresseeId == me }
                .compactMap { f in byId[f.requesterId].map { FriendRequest(friendship: f, profile: $0) } }
            outgoing = rows.filter { $0.status == "pending" && $0.requesterId == me }
                .compactMap { f in byId[f.addresseeId].map { FriendRequest(friendship: f, profile: $0) } }

            await loadFriendDays()
            await loadSentMeals()
        } catch {
            errorMessage = "Couldn't load friends."
            print("refreshFriends: \(error)")
        }
    }

    private func basicProfiles(_ ids: [UUID]) async throws -> [BasicProfile] {
        guard !ids.isEmpty else { return [] }
        return try await supabase.rpc("profiles_basic", params: ["ids": ids.map(\.uuidString)]).execute().value
    }

    /// What each friend who shares has eaten and which goals they've met today. The server only returns what each
    /// friend lets others see.
    private func loadFriendDays() async {
        guard !friends.isEmpty else { friendDays = [:]; return }
        let ids = friends.map(\.userId.uuidString)
        let start = Calendar.current.startOfDay(for: .now)
        async let ate: [SharedMeal]? = try? supabase.from("shared_meals")
            .select("id, user_id, food_name, eaten_at").in("user_id", values: ids)
            .gte("eaten_at", value: start).order("eaten_at", ascending: true).execute().value
        async let met: [SharedGoal]? = canSend ? (try? supabase.from("shared_goals")
            .select("user_id, goal_id, day, title, icon").in("user_id", values: ids)
            .eq("day", value: SharedGoal.dayFormat.string(from: start)).execute().value) : nil
        var days: [UUID: FriendDay] = [:]
        for meal in await ate ?? [] { days[meal.userId, default: FriendDay()].foods.append(meal.foodName) }
        for goal in await met ?? [] { days[goal.userId, default: FriendDay()].goals.append(goal.title) }
        friendDays = days
    }

    // MARK: - Sending meals

    /// Meals friends have sent me, newest first (only from people who are still friends).
    var inbox: [SentMeal] {
        let ids = Set(friends.map(\.userId))
        return sentMeals.filter { $0.recipientId == myId && ids.contains($0.senderId) }
    }
    var unseenCount: Int { inbox.filter { $0.seenAt == nil }.count }

    func sentMeals(with friend: UUID) -> [SentMeal] { sentMeals.filter { $0.senderId == friend || $0.recipientId == friend } }
    func friend(_ id: UUID) -> BasicProfile? { friends.first { $0.userId == id } }

    private func loadSentMeals() async {
        guard canSend else { sentMeals = []; return }
        let rows: [SentMeal]? = try? await supabase.from("sent_meals").select(SentMeal.columns)
            .gte("created_at", value: Date().addingTimeInterval(-30 * 86_400))
            .order("created_at", ascending: false).limit(100).execute().value
        if let rows { sentMeals = rows }
    }

    /// Sends the foods (names only) and a note to each friend. Returns an error message, or nil once it's sent.
    func sendMeal(_ foods: String, note: String, to recipients: [UUID]) async -> String? {
        guard let me = myId, !recipients.isEmpty else { return "Choose a friend first." }
        let foods = String(SocialRules.plain(foods).prefix(SentMeal.maxFoods))
        let note = String(SocialRules.plain(note).prefix(SentMeal.maxNote))
        guard !foods.isEmpty else { return "Add what you're eating first." }
        #if DEBUG
        if Self.demo != nil {
            sentMeals.insert(contentsOf: recipients.map {
                SentMeal(id: UUID(), senderId: me, recipientId: $0, foods: foods, note: note, createdAt: .now)
            }, at: 0)
            return nil
        }
        #endif
        struct Row: Encodable { let sender_id: UUID; let recipient_id: UUID; let foods: String; let note: String }
        do {
            let new: [SentMeal] = try await supabase.from("sent_meals")
                .insert(recipients.map { Row(sender_id: me, recipient_id: $0, foods: foods, note: note) })
                .select(SentMeal.columns).execute().value
            sentMeals.insert(contentsOf: new, at: 0)
            return nil
        } catch {
            return Self.isRateLimited(error) ? "You've sent a lot of meals today. Try again tomorrow."
                : Self.isCheckViolation(error) ? "Something in that message isn't allowed. Try different words."
                : "Couldn't send it. Check your connection and try again."
        }
    }

    /// The inbox has been looked at.
    func markSeen() async {
        let new = inbox.filter { $0.seenAt == nil }.map(\.id)
        guard !new.isEmpty else { return }
        for i in sentMeals.indices where new.contains(sentMeals[i].id) { sentMeals[i].seenAt = .now }
        if Self.isDemo { return }
        struct Seen: Encodable { let seen_at: Date }
        _ = try? await supabase.from("sent_meals").update(Seen(seen_at: .now)).in("id", values: new.map(\.uuidString)).execute()
    }

    /// Reacts to a meal I was sent; the same reaction again takes it back.
    func react(_ reaction: MealReaction, to meal: SentMeal) async {
        guard let i = sentMeals.firstIndex(where: { $0.id == meal.id }) else { return }
        let before = sentMeals[i].reaction
        let new = before == reaction ? nil : reaction
        sentMeals[i].reaction = new
        if Self.isDemo { return }
        struct Mark: Encodable {
            let reaction: MealReaction?
            // Written out even when nil: leaving it out wouldn't clear it.
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(reaction, forKey: .reaction)
            }
            enum CodingKeys: String, CodingKey { case reaction }
        }
        do {
            try await supabase.from("sent_meals").update(Mark(reaction: new)).eq("id", value: meal.id.uuidString).execute()
        } catch {
            if let i = sentMeals.firstIndex(where: { $0.id == meal.id }) { sentMeals[i].reaction = before }
            errorMessage = "Couldn't send your reaction."
        }
    }

    /// Removes a sent meal for both people.
    func remove(_ meal: SentMeal) async {
        guard !Self.isDemo else { sentMeals.removeAll { $0.id == meal.id }; return }
        do {
            try await supabase.from("sent_meals").delete().eq("id", value: meal.id.uuidString).execute()
            sentMeals.removeAll { $0.id == meal.id }
        } catch { errorMessage = "Couldn't remove it. Try again." }
    }

    // MARK: - Sharing the goals I meet

    /// This week's met goals, handed over whenever they change; sent only while goal sharing is on.
    func shareGoals(_ goals: [Goal], log: GoalLog) {
        guard Self.isEnabled, let me = myProfile?.userId ?? (Self.isDemo ? myId : nil) else { return }
        let met = SharedGoal.met(goals, log: log, userId: me)
        guard met != metGoals else { return }
        metGoals = met
        Task { await sendGoals() }
    }

    /// Makes the server's copy of this week match: adds what's been met, takes back what's been unticked or hidden.
    private func sendGoals() async {
        guard canSend, !Self.isDemo, let me = myId, let met = metGoals else { return }
        if UserDefaults.standard.bool(forKey: Self.goalPurgeKey), myProfile?.sharesGoals != true {
            if await purgeSharedGoals() { UserDefaults.standard.removeObject(forKey: Self.goalPurgeKey) }
        }
        guard myProfile?.sharesGoals == true, met != sentGoals else { return }
        UserDefaults.standard.removeObject(forKey: Self.goalPurgeKey)
        let monday = Calendar.current.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        do {
            let there: [SharedGoal] = try await supabase.from("shared_goals")
                .select("user_id, goal_id, day, title, icon").eq("user_id", value: me.uuidString)
                .gte("day", value: SharedGoal.dayFormat.string(from: monday)).execute().value
            let wanted = Set(met.map(\.id))
            for old in there where !wanted.contains(old.id) {
                try await supabase.from("shared_goals").delete().eq("user_id", value: me.uuidString)
                    .eq("goal_id", value: old.goalId.uuidString).eq("day", value: old.day).execute()
            }
            let new = met.filter { !there.contains($0) }
            if !new.isEmpty {
                do { try await supabase.from("shared_goals").upsert(new, onConflict: "user_id,goal_id,day").execute() } catch {
                    // One title the server refuses fails them all: send them one at a time, as with meals.
                    guard error is PostgrestError else { throw error }
                    for goal in new { _ = try? await supabase.from("shared_goals").upsert(goal, onConflict: "user_id,goal_id,day").execute() }
                }
            }
            sentGoals = met
        } catch {
            print("sendGoals: \(error)")
        }
    }

    /// A goal that's been deleted or hidden from friends: every day of it goes.
    func unshareGoal(_ id: UUID) {
        guard canSend, !Self.isDemo, let me = myId else { return }
        Task {
            _ = try? await supabase.from("shared_goals").delete().eq("user_id", value: me.uuidString)
                .eq("goal_id", value: id.uuidString).execute()
        }
    }

    private func purgeSharedGoals() async -> Bool {
        guard let me = myId else { return false }
        return (try? await supabase.from("shared_goals").delete().eq("user_id", value: me.uuidString).execute()) != nil
    }

    /// Goals a friend met on a day. Nil if they couldn't be loaded.
    func goals(for userId: UUID, on day: Date) async -> [SharedGoal]? {
        #if DEBUG
        if let demo = Self.demo { return demo.goals(for: userId, on: day) }
        #endif
        guard canSend else { return [] }
        return try? await supabase.from("shared_goals").select("user_id, goal_id, day, title, icon")
            .eq("user_id", value: userId.uuidString)
            .eq("day", value: SharedGoal.dayFormat.string(from: day)).order("created_at", ascending: true).execute().value
    }

    // MARK: - Search and requests

    /// People matching a name or username (3 characters or more), or what went wrong.
    func search(_ query: String) async -> Result<[BasicProfile], SearchProblem> {
        #if DEBUG
        if let demo = Self.demo {
            let q = query.lowercased()
            return .success(q.count < 3 ? [] : demo.strangers.filter { $0.username.contains(q) || $0.name.lowercased().contains(q) })
        }
        #endif
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 3 else { return .success([]) }
        do {
            return .success(try await supabase.rpc("search_profiles", params: ["q": q]).execute().value)
        } catch {
            return .failure(SearchProblem(message: Self.isRateLimited(error)
                ? "That's a lot of searches. Wait a little and try again."
                : "Couldn't search. Check your connection and try again."))
        }
    }

    struct SearchProblem: Error { let message: String }

    enum Relation { case none, friend, requestSent, requestReceived(Friendship) }

    func relation(to userId: UUID) -> Relation {
        guard let me = myId, let f = friendships.first(where: { $0.other(than: me) == userId }) else { return .none }
        if f.status == "accepted" { return .friend }
        return f.requesterId == me ? .requestSent : .requestReceived(f)
    }

    func sendRequest(to userId: UUID) async {
        guard let me = myId else { return }
        #if DEBUG
        if let demo = Self.demo {
            friendships.append(Friendship(id: UUID(), requesterId: me, addresseeId: userId, status: "pending"))
            rebuild(demo); return
        }
        #endif
        struct NewRequest: Encodable { let requester_id: UUID; let addressee_id: UUID }
        do {
            try await supabase.from("friendships").insert(NewRequest(requester_id: me, addressee_id: userId)).execute()
            await refreshFriends()
        } catch {
            errorMessage = Self.isUniqueViolation(error) ? "A request already exists."
                : Self.isRateLimited(error) ? "You've sent a lot of requests today. Try again tomorrow."
                : "Couldn't send request."
        }
    }

    func accept(_ friendship: Friendship) async {
        #if DEBUG
        if let demo = Self.demo, let i = friendships.firstIndex(where: { $0.id == friendship.id }) {
            friendships[i].status = "accepted"; rebuild(demo); return
        }
        #endif
        struct Accept: Encodable { let status = "accepted" }
        do {
            try await supabase.from("friendships").update(Accept()).eq("id", value: friendship.id.uuidString).execute()
            await refreshFriends()
        } catch { errorMessage = "Couldn't accept request." }
    }

    /// Declines a request, cancels one you sent, or removes a friend.
    func removeFriendship(_ friendship: Friendship) async {
        #if DEBUG
        if let demo = Self.demo { friendships.removeAll { $0.id == friendship.id }; rebuild(demo); return }
        #endif
        do {
            try await supabase.from("friendships").delete().eq("id", value: friendship.id.uuidString).execute()
            await refreshFriends()
        } catch { errorMessage = "Couldn't update friendship." }
    }

    func removeFriendship(with userId: UUID) async {
        guard let me = myId, let f = friendships.first(where: { $0.other(than: me) == userId }) else { return }
        await removeFriendship(f)
    }

    // MARK: - A friend's profile and meals

    func fullProfile(_ userId: UUID) async -> PublicProfile? {
        #if DEBUG
        if let demo = Self.demo, let card = (demo.friends + demo.strangers + demo.incoming).first(where: { $0.userId == userId }) {
            return PublicProfile(userId: card.userId, username: card.username, displayName: card.displayName, bio: "",
                                 avatarUrl: nil, isPrivate: card.isPrivate,
                                 mealVisibility: demo.sharing.contains(userId) ? .friends : .nobody,
                                 goalVisibility: demo.sharing.contains(userId) ? .friends : .nobody)
        }
        #endif
        let rows: [PublicProfile]? = try? await supabase.from("public_profiles")
            .select().eq("user_id", value: userId.uuidString).limit(1).execute().value
        return rows?.first
    }

    func meals(for userId: UUID, on day: Date) async -> [SharedMeal]? {
        #if DEBUG
        if let demo = Self.demo { return demo.meals(for: userId, on: day) }
        #endif
        let start = Calendar.current.startOfDay(for: day)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        let rows: [SharedMeal]? = try? await supabase.from("shared_meals")
            .select("id, user_id, food_name, eaten_at").eq("user_id", value: userId.uuidString)
            .gte("eaten_at", value: start).lt("eaten_at", value: end)
            .order("eaten_at", ascending: true).execute().value
        return rows
    }

    // MARK: - Publishing my meals

    private var sharingEnabled: Bool { Self.isEnabled && (myProfile.map { $0.mealVisibility != .nobody } ?? false) }

    func publish(_ meal: MealEntry) {
        guard sharingEnabled, let me = myId else { return }
        let row = SocialRules.shareable(SharedMeal(meal, userId: me))
        Task { _ = try? await supabase.from("shared_meals").upsert(row).execute() }
    }

    func unpublish(mealId: UUID) {
        // Even with friends off: something shared from an earlier version still comes down with the meal.
        guard myId != nil, !Self.isDemo else { return }
        Task {
            do { try await supabase.from("shared_meals").delete().eq("id", value: mealId.uuidString).execute() } catch {
                // Offline: remembered and removed at the next launch, so friends don't keep seeing it.
                let waiting = UserDefaults.standard.stringArray(forKey: Self.unpublishKey) ?? []
                UserDefaults.standard.set(Array((waiting + [mealId.uuidString]).suffix(200)), forKey: Self.unpublishKey)
            }
        }
    }

    private static let unpublishKey = "pendingUnpublish", purgeKey = "pendingMealPurge", goalPurgeKey = "pendingGoalPurge"

    /// Removals that failed before (no connection), tried again.
    private func retryRemovals() async {
        if UserDefaults.standard.bool(forKey: Self.purgeKey) {
            // Sharing may have been turned back on since; then there's nothing to take down.
            if myProfile?.mealVisibility != .nobody { UserDefaults.standard.removeObject(forKey: Self.purgeKey) }
            else if await purgeSharedMeals() { UserDefaults.standard.removeObject(forKey: Self.purgeKey) }
        }
        let waiting = UserDefaults.standard.stringArray(forKey: Self.unpublishKey) ?? []
        guard !waiting.isEmpty else { return }
        if (try? await supabase.from("shared_meals").delete().in("id", values: waiting).execute()) != nil {
            UserDefaults.standard.removeObject(forKey: Self.unpublishKey)
        }
    }

    /// Re-sends the last week so meals logged offline (or before sharing was enabled) catch up.
    func backfill(_ meals: [MealEntry]) async {
        guard sharingEnabled, let me = myId, !meals.isEmpty else { return }
        let cutoff = Date().addingTimeInterval(-7 * 86_400)
        let rows = meals.filter { $0.date >= cutoff }.map { SocialRules.shareable(SharedMeal($0, userId: me)) }
        guard !rows.isEmpty else { return }
        do { try await supabase.from("shared_meals").upsert(rows).execute() } catch {
            // One meal the server refuses fails the whole batch: send them one at a time instead. Nothing to gain
            // from that when the problem is the connection.
            guard error is PostgrestError else { return }
            for row in rows { _ = try? await supabase.from("shared_meals").upsert(row).execute() }
        }
    }

    @discardableResult
    private func purgeSharedMeals() async -> Bool {
        guard let me = myId else { return false }
        return (try? await supabase.from("shared_meals").delete().eq("user_id", value: me.uuidString).execute()) != nil
    }

    // MARK: - Helpers

    private static func isUniqueViolation(_ error: Error) -> Bool {
        (error as? PostgrestError)?.code == "23505"
    }

    /// A server rule on what may be written (length, hidden characters, reserved names, the word filter).
    private static func isCheckViolation(_ error: Error) -> Bool {
        (error as? PostgrestError)?.code == "23514"
    }

    /// A server rate limit (friend requests, search, reports, sent meals).
    private static func isRateLimited(_ error: Error) -> Bool {
        (error as? PostgrestError)?.code == "P0001"
    }

    // MARK: - Blocking and reporting

    /// Blocks someone: each is hidden from the other everywhere, and any friendship or request between them ends.
    func block(_ userId: UUID) async -> Bool {
        guard let me = myId else { return false }
        struct Row: Encodable { let blocker_id: UUID; let blocked_id: UUID }
        do {
            try await supabase.from("blocks").insert(Row(blocker_id: me, blocked_id: userId)).execute()
            await refreshFriends()
            return true
        } catch {
            if Self.isUniqueViolation(error) { await refreshFriends(); return true }
            errorMessage = "Couldn't block. Try again."
            return false
        }
    }

    func unblock(_ userId: UUID) async {
        guard myId != nil else { return }
        do {
            try await supabase.from("blocks").delete().eq("blocked_id", value: userId.uuidString).execute()
            await refreshFriends()
        } catch { errorMessage = "Couldn't unblock. Try again." }
    }

    /// Sends a report for review. Returns an error message, or nil once it's sent.
    func report(_ userId: UUID, reason: ReportReason, detail: String = "") async -> String? {
        guard let me = myId else { return "Sign in to report." }
        struct Row: Encodable { let reporter_id: UUID; let reported_id: UUID; let reason: String; let detail: String }
        do {
            try await supabase.from("reports").insert(Row(reporter_id: me, reported_id: userId, reason: reason.rawValue,
                                                          detail: String(SocialRules.plain(detail).prefix(500)))).execute()
            return nil
        } catch {
            return Self.isRateLimited(error) ? "You've sent a lot of reports today. Try again tomorrow."
                : "Couldn't send the report. Try again."
        }
    }
}

// MARK: - Demo (DEBUG only)

#if DEBUG
extension SocialService {
    /// `-demoFriends`: made-up friends, a request, their food and goals, and a few sent meals, so the screens can be
    /// seen without two accounts.
    struct Demo {
        let me = UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!
        let friends: [BasicProfile]
        let strangers: [BasicProfile]
        let incoming: [BasicProfile]
        /// The friends who share.
        var sharing: Set<UUID> { Set(friends.prefix(3).map(\.userId)) }

        private static let menus: [[(Int, String)]] = [
            [(8, "Oatmeal with berries"), (12, "Salmon poke bowl"), (16, "Apple with peanut butter"), (19, "Lentil soup")],
            [(7, "Scrambled eggs"), (7, "Sourdough toast"), (13, "Steak and rice"), (20, "Greek yogurt with honey")],
            [(9, "Banana pancakes"), (13, "Falafel wrap"), (19, "Mushroom risotto")],
        ]
        private static let done: [[(String, String)]] = [
            [("Drink water", "drop"), ("Eat vegetables", "carrot"), ("Morning sun", "sunrise")],
            [("Hit protein", "bolt"), ("Walk 30 min", "figure.walk")],
            [("Cook at home", "frying.pan")],
        ]

        private func index(_ id: UUID) -> Int? { sharing.contains(id) ? friends.firstIndex { $0.userId == id } : nil }

        func meals(for id: UUID, on day: Date) -> [SharedMeal] {
            guard let i = index(id) else { return [] }
            let cal = Calendar.current
            let ago = cal.dateComponents([.day], from: cal.startOfDay(for: day), to: cal.startOfDay(for: .now)).day ?? 0
            let menu = Self.menus[(i + ago) % Self.menus.count]
            return menu.compactMap { hour, name in
                guard let at = cal.date(bySettingHour: hour, minute: 10, second: 0, of: day), at <= .now || hour == menu[0].0 else { return nil }
                return SharedMeal(id: UUID(), userId: id, foodName: name, eatenAt: at)
            }
        }

        func goals(for id: UUID, on day: Date) -> [SharedGoal] {
            guard let i = index(id) else { return [] }
            return Self.done[i].map {
                SharedGoal(userId: id, goalId: UUID(), day: SharedGoal.dayFormat.string(from: day), title: $0.0, icon: $0.1)
            }
        }

        var sent: [SentMeal] {
            [SentMeal(id: UUID(), senderId: friends[0].userId, recipientId: me, foods: "Salmon poke bowl, edamame, green tea",
                      note: "You have to try this place", createdAt: .now.addingTimeInterval(-25 * 60)),
             SentMeal(id: UUID(), senderId: me, recipientId: friends[0].userId, foods: "Chicken burrito bowl",
                      note: "", createdAt: .now.addingTimeInterval(-22 * 3600), seenAt: .now, reaction: .want),
             SentMeal(id: UUID(), senderId: friends[1].userId, recipientId: me, foods: "Steak, rice, broccoli",
                      note: "Post-gym", createdAt: .now.addingTimeInterval(-26 * 3600), seenAt: .now, reaction: .nice)]
        }
    }

    static let demo: Demo? = {
        guard ProcessInfo.processInfo.arguments.contains("-demoFriends") else { return nil }
        func person(_ n: Int, _ username: String, _ name: String) -> BasicProfile {
            BasicProfile(userId: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!,
                         username: username, displayName: name, avatarUrl: nil, isPrivate: false)
        }
        return Demo(friends: [person(1, "maya.eats", "Maya Chen"), person(2, "jordanlifts", "Jordan Reyes"),
                              person(3, "sam_k", "Sam Kowalski"), person(4, "priya", "Priya Nair")],
                    strangers: [person(5, "alex_runs", "Alex Morgan"), person(6, "alexis", "Alexis Park")],
                    incoming: [person(7, "theo.b", "Theo Brooks")])
    }()

    /// The demo's starting state, once; after that taps change it like the real thing would.
    fileprivate func apply(_ demo: Demo) {
        serverReady = true
        serverChecked = true
        canSend = true
        if friendships.isEmpty {
            friendships = demo.friends.map {
                Friendship(id: UUID(), requesterId: demo.me, addresseeId: $0.userId, status: "accepted")
            } + demo.incoming.map { Friendship(id: UUID(), requesterId: $0.userId, addresseeId: demo.me, status: "pending") }
            sentMeals = demo.sent
        }
        rebuild(demo)
    }

    fileprivate func rebuild(_ demo: Demo) {
        let people = Dictionary(uniqueKeysWithValues: (demo.friends + demo.strangers + demo.incoming).map { ($0.userId, $0) })
        friends = friendships.filter { $0.status == "accepted" }.compactMap { people[$0.other(than: demo.me)] }
            .sorted { $0.name < $1.name }
        incoming = friendships.filter { $0.status == "pending" && $0.addresseeId == demo.me }
            .compactMap { f in people[f.requesterId].map { FriendRequest(friendship: f, profile: $0) } }
        outgoing = friendships.filter { $0.status == "pending" && $0.requesterId == demo.me }
            .compactMap { f in people[f.addresseeId].map { FriendRequest(friendship: f, profile: $0) } }
        friendDays = Dictionary(uniqueKeysWithValues: demo.sharing.map { id in
            (id, FriendDay(foods: demo.meals(for: id, on: .now).map(\.foodName), goals: demo.goals(for: id, on: .now).map(\.title)))
        })
        if myProfile == nil {
            myProfile = PublicProfile(userId: demo.me, username: "om", displayName: "Om", bio: "", avatarUrl: nil,
                                      isPrivate: false, mealVisibility: .friends, goalVisibility: .nobody)
        }
    }
}
#endif
