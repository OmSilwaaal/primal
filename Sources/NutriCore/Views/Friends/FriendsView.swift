import SwiftUI
import SwiftData

/// Friends, in the app's glass: requests waiting for you, a button to send someone what you're eating, meals friends
/// have sent you, then everyone with what they've shared today (foods and goals met) and what they can see of yours.
/// No scores, calories or rankings: this page is for food, not for comparing bodies.
struct FriendsView: View {
    @StateObject private var social = SocialService.shared
    @Query private var recentMeals: [MealEntry]
    @State private var showAdd = false
    @State private var sending = false
    /// Foods from a sent meal, being logged as mine.
    @State private var logging: TypedMealText?
    /// The friend whose page is pushed. Not `NavigationLink(value:)`: this page is itself pushed by an item, and
    /// SwiftUI can't find a value's destination from there (it showed a warning sign and came straight back).
    @State private var opened: BasicProfile?

    init() {
        let start = Calendar.current.date(byAdding: .day, value: -7, to: Calendar.current.startOfDay(for: .now)) ?? .now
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
                                ForEach(social.incoming) { request in RequestRow(request: request) { opened = request.profile } }
                            }
                        }
                        if social.canSend, !social.friends.isEmpty {
                            Button { Haptics.tap(); sending = true } label: {
                                Label("Send a meal", systemImage: "paperplane").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bentoPrimary)
                        }
                        if !social.inbox.isEmpty {
                            section("Sent to you") {
                                ForEach(social.inbox.prefix(3)) { meal in
                                    SentMealCard(meal: meal, friend: social.friend(meal.senderId)) { logging = .init(text: $0) }
                                }
                            }
                        }
                        section("Friends") {
                            if social.friends.isEmpty {
                                emptyFriends
                            } else {
                                ForEach(social.friends) { friend in
                                    Button { Haptics.tap(); opened = friend } label: {
                                        FriendRow(friend: friend, day: social.friendDays[friend.userId])
                                    }
                                    .buttonStyle(SmoothButtonStyle())
                                }
                            }
                        }
                        if let profile = social.myProfile { sharing(profile) }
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
        .navigationDestination(item: $opened) { FriendProfileView(profile: $0) }
        .sheet(isPresented: $showAdd) { AddFriendView() }
        .sheet(isPresented: $sending) { SendMealSheet() }
        .sheet(item: $logging) { TypedMealSheet(text: $0.text) }
        // Read once it's been on screen: the new dots stay for this visit's first look.
        .onDisappear { Task { await social.markSeen() } }
        .task {
            if social.myId != nil { await social.refreshFriends() }
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-uiTestFriend"), i + 1 < args.count {
                opened = (social.friends + social.incoming.map(\.profile)).first { $0.username == args[i + 1] }
            }
            if args.contains("-uiTestAddFriend") { showAdd = true }
            if args.contains("-uiTestSendMeal") { sending = true }
            #endif
        }
        .animation(Motion.page, value: social.friends)
        .animation(Motion.page, value: social.incoming.count)
        .animation(Motion.page, value: social.outgoing.count)
        .animation(Motion.page, value: social.sentMeals)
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

    // MARK: What friends see

    /// Two switches, both off until you turn them on.
    private func sharing(_ profile: PublicProfile) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("What friends see").font(.ui(size: 17, weight: .semibold)).foregroundColor(Mono.text)
                    .accessibilityAddTraits(.isHeader)
                Text("Never your calories, amounts, weight or targets.").font(.ui(size: 13)).foregroundColor(Mono.label)
            }
            toggle("What I eat", "Food names and times", isOn: profile.sharesMeals) { on in
                await save(profile, meals: on ? .friends : .nobody)
                if on { await social.backfill(recentMeals) }
            }
            if social.canSend {
                toggle("Goals I hit", "Hide any single goal from its page", isOn: profile.sharesGoals) { on in
                    await save(profile, goals: on ? .friends : .nobody)
                }
            }
        }
        .padding(18)
        .vitalisGlass(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func toggle(_ title: String, _ detail: String, isOn: Bool, _ set: @escaping (Bool) async -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { on in Haptics.selection(); Task { await set(on) } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
                Text(detail).font(.ui(size: 12)).foregroundColor(Mono.label)
            }
        }
        .tint(.ncMoss)
    }

    private func save(_ profile: PublicProfile, meals: MealVisibility? = nil, goals: GoalVisibility? = nil) async {
        if let error = await social.saveProfile(.init(
            displayName: profile.displayName, username: profile.username, bio: profile.bio, isPrivate: profile.isPrivate,
            mealVisibility: meals ?? profile.mealVisibility, goalVisibility: goals)) {
            ToastCenter.shared.show(error)
        }
    }

    // MARK: Empty and signed-out

    private var emptyFriends: some View {
        VStack(spacing: 14) {
            Text("No friends yet").font(.ui(size: 17, weight: .semibold)).foregroundColor(Mono.text)
            Text("Find someone by their name or @username, then send each other what you're eating.")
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
            Image(systemName: "person.2").font(.ui(size: 34, weight: .light)).foregroundColor(Mono.text).padding(.bottom, 4)
            Text("Sign in to add friends").font(.ui(size: 19, weight: .bold)).foregroundColor(Mono.text)
            Text("With an account you can send each other meals and share the goals you hit. Sign in from Settings.")
                .font(.ui(size: 14)).foregroundColor(Mono.label).multilineTextAlignment(.center)
        }
        .padding(26)
        .frame(maxWidth: .infinity)
        .vitalisGlass(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.top, 40)
    }

    private var notReady: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.2").font(.ui(size: 34, weight: .light)).foregroundColor(Mono.text).padding(.bottom, 4)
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

/// A friend, with what they've shared today; just their username when that's nothing.
private struct FriendRow: View {
    let friend: BasicProfile
    let day: FriendDay?

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(url: friend.avatarUrl, name: friend.name, size: 46).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(friend.name).font(.ui(size: 16, weight: .semibold)).foregroundColor(Mono.text).lineLimit(1)
                if let foods = day?.foodsText { line("fork.knife", foods) }
                if let goals = day?.goalsText { line("checkmark.circle", goals) }
                if day?.foodsText == nil, day?.goalsText == nil {
                    Text("@\(friend.username)").font(.ui(size: 13)).foregroundColor(Mono.label).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.ui(size: 12, weight: .semibold)).foregroundColor(Mono.label)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .vitalisGlass(RoundedRectangle(cornerRadius: 24, style: .continuous), interactive: true)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityHint("Shows what they've shared")
    }

    private func line(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.ui(size: 11, weight: .medium)).frame(width: 14)
            Text(text).font(.ui(size: 13)).lineLimit(1)
        }
        .foregroundColor(Mono.label)
    }
}

private struct RequestRow: View {
    let request: FriendRequest
    let onOpen: () -> Void
    @StateObject private var social = SocialService.shared

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) {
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
