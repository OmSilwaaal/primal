import SwiftUI
import SwiftData

/// Friends, in the app's glass: the ᛉ and "Friends" with Add beside it, last week's trophies ranked (you included),
/// requests waiting for you, everyone you're friends with and their latest trophy, then requests you've sent.
/// Tap anyone to see their trophies.
struct FriendsView: View {
    @StateObject private var social = SocialService.shared
    @Query private var profiles: [UserProfile]
    @Query private var recentMeals: [MealEntry]
    @State private var showAdd = false
    /// Opened without a tap (the debug screenshots' `-uiTestFriend <username>`).
    @State private var opened: BasicProfile?

    init() {
        let start = Calendar.current.date(byAdding: .day, value: -21, to: Calendar.current.startOfDay(for: .now)) ?? .now
        _recentMeals = Query(filter: #Predicate<MealEntry> { $0.date >= start })
    }

    var body: some View {
        ZStack {
            AppBackdrop()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    if social.myId == nil {
                        signedOut
                    } else if social.serverChecked && !social.serverReady {
                        notReady
                    } else {
                        if !social.incoming.isEmpty {
                            section("Requests") {
                                ForEach(social.incoming) { RequestRow(request: $0) }
                            }
                        }
                        if !ranking.isEmpty { leaderboard }
                        section("Friends") {
                            if social.friends.isEmpty {
                                emptyFriends
                            } else {
                                ForEach(social.friends) { friend in
                                    NavigationLink(value: friend) {
                                        FriendRow(friend: friend, trophy: social.friendTrophies[friend.userId])
                                    }
                                    .buttonStyle(SmoothButtonStyle())
                                }
                            }
                        }
                        if !social.outgoing.isEmpty {
                            section("Sent") {
                                ForEach(social.outgoing) { SentRow(request: $0) }
                            }
                        }
                        if let error = social.errorMessage {
                            Text(error).font(.ui(size: 13)).foregroundColor(.ncError)
                        }
                    }
                }
                .padding(.horizontal, Bento.margin)
                .padding(.top, 8)
                .padding(.bottom, 120)
            }
            .refreshable { await social.refreshFriends() }
        }
        .navigationDestination(for: BasicProfile.self) { FriendProfileView(profile: $0) }
        .navigationDestination(item: $opened) { FriendProfileView(profile: $0) }
        .sheet(isPresented: $showAdd) { AddFriendView() }
        .task {
            if social.myId != nil { await social.refreshFriends() }
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-uiTestFriend"), i + 1 < args.count {
                opened = (social.friends + social.incoming.map(\.profile)).first { $0.username == args[i + 1] }
            }
            if args.contains("-uiTestAddFriend") { showAdd = true }
            #endif
        }
        .animation(Motion.page, value: social.friends)
        .animation(Motion.page, value: social.incoming.count)
        .animation(Motion.page, value: social.outgoing.count)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            AlgizMark().fill(Color.ncPrimary)
                .frame(width: 22, height: 28)
                .accessibilityHidden(true)
            Text("Friends").font(.display(30)).foregroundColor(Mono.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if social.myId != nil {
                Button { Haptics.tap(); showAdd = true } label: {
                    Image(systemName: "person.badge.plus").font(.ui(size: 18, weight: .medium)).foregroundColor(.white)
                        .frame(width: 48, height: 48)
                        .vitalisGlass(Circle(), interactive: true)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add friend")
            }
        }
    }

    // MARK: Last week, ranked

    /// The week before this one, Monday as "yyyy-MM-dd".
    private var lastMonday: String {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = .current
        let thisMonday = cal.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
        return WeeklyTrophy.dayFormat.string(from: cal.date(byAdding: .day, value: -7, to: thisMonday) ?? thisMonday)
    }

    /// Your own last week, scored here from your meals (so it shows even before it's been sent).
    private var myLastWeek: WeeklyTrophy? {
        guard let me = social.myId else { return nil }
        let goals = profiles.first.map(NutrientGoals.from) ?? .default
        guard let week = WeeklyTrophy.finishedWeeks(meals: recentMeals, goals: goals, userId: me, count: 1).first,
              week.week_start == lastMonday else { return nil }
        return WeeklyTrophy(userId: me, weekStart: week.week_start, score: week.score, loggedDays: week.logged_days,
                            tier: WeeklyTrophy.tier(forScore: week.score).rawValue)
    }

    private struct Entry: Identifiable {
        let id: UUID
        let name: String
        let avatarUrl: String?
        let trophy: WeeklyTrophy
        let isMe: Bool
    }

    private var ranking: [Entry] {
        var entries = social.friends.compactMap { f -> Entry? in
            guard let t = social.friendTrophies[f.userId], t.weekStart == lastMonday else { return nil }
            return Entry(id: f.userId, name: f.name, avatarUrl: f.avatarUrl, trophy: t, isMe: false)
        }
        guard !entries.isEmpty else { return [] }
        if let mine = myLastWeek, let me = social.myId {
            entries.append(Entry(id: me, name: "You", avatarUrl: social.myProfile?.avatarUrl, trophy: mine, isMe: true))
        }
        return entries.sorted { $0.trophy.score > $1.trophy.score }
    }

    private var leaderboard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Last week").font(.ui(size: 17, weight: .semibold)).foregroundColor(Mono.text)
                Spacer()
                Text(weekRange).font(.mono(11, .semibold)).tracking(0.8).textCase(.uppercase).foregroundColor(Mono.label)
            }
            .padding(.bottom, 6)
            ForEach(Array(ranking.enumerated()), id: \.element.id) { i, entry in
                HStack(spacing: 12) {
                    Text("\(i + 1)").font(.mono(13, .semibold)).foregroundColor(Mono.label).frame(width: 18)
                    AvatarView(url: entry.avatarUrl, name: entry.isMe ? (social.myProfile?.name ?? "You") : entry.name, size: 34)
                    Text(entry.name).font(.ui(size: 15, weight: entry.isMe ? .bold : .medium)).foregroundColor(Mono.text)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    TrophyScoreLabel(trophy: entry.trophy)
                }
                .padding(.vertical, 7)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(18)
        .vitalisGlass(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var weekRange: String {
        guard let monday = WeeklyTrophy.dayFormat.date(from: lastMonday),
              let sunday = Calendar.current.date(byAdding: .day, value: 6, to: monday) else { return "" }
        let f = Date.FormatStyle().month(.abbreviated).day()
        return "\(monday.formatted(f)) – \(sunday.formatted(f))"
    }

    // MARK: Empty and signed-out

    private var emptyFriends: some View {
        VStack(spacing: 14) {
            Text("No friends yet").font(.ui(size: 17, weight: .semibold)).foregroundColor(Mono.text)
            Text("Find someone by their name or @username, and you'll see each other's trophies every week.")
                .font(.ui(size: 14)).foregroundColor(Mono.label).multilineTextAlignment(.center)
            Button("Add a friend") { showAdd = true }
                .buttonStyle(BentoCapsuleButtonStyle(solid: true, height: 48))
                .padding(.top, 4)
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .vitalisGlass(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var signedOut: some View {
        VStack(spacing: 12) {
            TrophyBadge(tier: .gold, size: 40).padding(.bottom, 4)
            Text("Sign in to add friends").font(.ui(size: 19, weight: .bold)).foregroundColor(Mono.text)
            Text("Friends need an account, so you can see each other's weekly trophies. Sign in from Settings.")
                .font(.ui(size: 14)).foregroundColor(Mono.label).multilineTextAlignment(.center)
        }
        .padding(26)
        .frame(maxWidth: .infinity)
        .vitalisGlass(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.top, 40)
    }

    private var notReady: some View {
        VStack(spacing: 12) {
            TrophyBadge(tier: .silver, size: 40).padding(.bottom, 4)
            Text("Friends is almost here").font(.ui(size: 19, weight: .bold)).foregroundColor(Mono.text)
            Text("We're switching it on. Check back soon, or pull down to try again.")
                .font(.ui(size: 14)).foregroundColor(Mono.label).multilineTextAlignment(.center)
        }
        .padding(26)
        .frame(maxWidth: .infinity)
        .vitalisGlass(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.top, 40)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.mono(12, .semibold)).tracking(0.9).textCase(.uppercase).foregroundColor(Mono.label)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

// MARK: - Rows

private struct FriendRow: View {
    let friend: BasicProfile
    let trophy: WeeklyTrophy?

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(url: friend.avatarUrl, name: friend.name, size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(friend.name).font(.ui(size: 16, weight: .semibold)).foregroundColor(Mono.text).lineLimit(1)
                Text("@\(friend.username)").font(.ui(size: 13)).foregroundColor(Mono.label).lineLimit(1)
            }
            Spacer(minLength: 8)
            TrophyScoreLabel(trophy: trophy)
            Image(systemName: "chevron.right").font(.ui(size: 12, weight: .semibold)).foregroundColor(Mono.label)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .vitalisGlass(RoundedRectangle(cornerRadius: 24, style: .continuous), interactive: true)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityHint("Shows their trophies")
    }
}

private struct RequestRow: View {
    let request: FriendRequest
    @StateObject private var social = SocialService.shared

    var body: some View {
        HStack(spacing: 12) {
            NavigationLink(value: request.profile) {
                HStack(spacing: 12) {
                    AvatarView(url: request.profile.avatarUrl, name: request.profile.name, size: 46)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(request.profile.name).font(.ui(size: 16, weight: .semibold)).foregroundColor(Mono.text)
                            .lineLimit(1)
                        Text("wants to be friends").font(.ui(size: 13)).foregroundColor(Mono.label)
                    }
                }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 8)
            Button { Haptics.tap(); Task { await social.removeFriendship(request.friendship) } } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.bentoRound)
            .accessibilityLabel("Decline request from \(request.profile.name)")
            Button { Haptics.success(); Task { await social.accept(request.friendship) } } label: {
                Image(systemName: "checkmark").font(.ui(size: 16, weight: .bold)).foregroundColor(Mono.onWhite)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Mono.text))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Accept request from \(request.profile.name)")
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .vitalisGlass(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

private struct SentRow: View {
    let request: FriendRequest
    @StateObject private var social = SocialService.shared

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(url: request.profile.avatarUrl, name: request.profile.name, size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(request.profile.name).font(.ui(size: 15, weight: .medium)).foregroundColor(Mono.text).lineLimit(1)
                Text("Request sent").font(.ui(size: 12)).foregroundColor(Mono.label)
            }
            Spacer()
            Button("Cancel") { Task { await social.removeFriendship(request.friendship) } }
                .font(.ui(size: 14, weight: .medium))
                .foregroundColor(Mono.label)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

/// A small empty or note card, used on a friend's profile.
struct EmptyState: View {
    let icon: String
    let title: String
    let message: String
    var compact = false

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.ui(size: compact ? 22 : 34, weight: .light)).foregroundColor(Mono.label)
            Text(title).font(.ui(size: compact ? 16 : 20, weight: .semibold)).foregroundColor(Mono.text)
                .multilineTextAlignment(.center)
            if !message.isEmpty {
                Text(message).font(.ui(size: 14)).foregroundColor(Mono.label).multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, compact ? 22 : 0)
        .frame(maxWidth: .infinity)
        .modifier(OptionalCard(enabled: compact))
    }
}

private struct OptionalCard: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.vitalisGlass(RoundedRectangle(cornerRadius: 24, style: .continuous)) } else { content }
    }
}
