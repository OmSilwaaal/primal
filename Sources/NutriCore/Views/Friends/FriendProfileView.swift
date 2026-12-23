import SwiftUI

/// Someone's profile: who they are and what you are to each other, then (for friends) the day they've shared, with the
/// goals they met and what they ate, and the meals you've sent each other. Report and Block are always in the "…" menu.
struct FriendProfileView: View {
    let profile: BasicProfile
    @StateObject private var social = SocialService.shared
    @State private var full: PublicProfile?
    @State private var meals: [SharedMeal] = []
    @State private var goals: [SharedGoal] = []
    @State private var sending = false
    @State private var logging: TypedMealText?
    @State private var dayOffset = 0 // 0 = today, -1 = yesterday...
    @State private var isLoading = true
    @State private var dayFailed = false
    @State private var confirmRemove = false
    @State private var confirmBlock = false
    @State private var choosingReportReason = false
    @Environment(\.dismiss) private var dismiss

    private var day: Date { Calendar.current.date(byAdding: .day, value: dayOffset, to: .now) ?? .now }
    private var isFriend: Bool { if case .friend = social.relation(to: profile.userId) { return true } else { return false } }

    var body: some View {
        ZStack {
            AppBackdrop()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 20) {
                    header
                    actions
                    if isFriend {
                        if let full, full.sharesMeals || full.sharesGoals {
                            daySection(full)
                        } else if !isLoading {
                            EmptyState(icon: "fork.knife", title: "Nothing shared yet",
                                       message: "\(profile.name) keeps their food and goals to themselves. You can still send each other meals.",
                                       compact: true)
                        }
                        exchanged
                    } else if !isLoading {
                        EmptyState(icon: "lock", title: "Become friends first",
                                   message: "Then you can send each other meals, and see what you each choose to share.", compact: true)
                    }
                }
                .padding(.horizontal, Bento.margin)
                .padding(.top, 8)
                .padding(.bottom, 120)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        // Each day cancels the last one's request, so quick taps can't end on the wrong day's meals.
        .task(id: dayOffset) { await loadDay() }
        .sheet(isPresented: $sending) { SendMealSheet(to: profile) }
        .sheet(item: $logging) { TypedMealSheet(text: $0.text) }
        .animation(Motion.page, value: social.sentMeals)
        .onChange(of: social.friends) { _, _ in Task { await load() } }
        .confirmationDialog("Remove \(profile.name) from your friends?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove friend", role: .destructive) { Task { await social.removeFriendship(with: profile.userId) } }
        }
        // Report and Block (App Store guideline 1.2): always one tap away on anyone's profile.
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { choosingReportReason = true } label: { Label("Report", systemImage: "flag") }
                    if social.blocked.contains(profile.userId) {
                        Button { Task { await social.unblock(profile.userId) } } label: {
                            Label("Unblock", systemImage: "hand.raised.slash")
                        }
                    } else {
                        Button(role: .destructive) { confirmBlock = true } label: { Label("Block", systemImage: "hand.raised") }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.ui(size: 17, weight: .semibold)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("More options for \(profile.name)")
            }
        }
        .confirmationDialog("Report \(profile.name)?", isPresented: $choosingReportReason, titleVisibility: .visible) {
            ForEach(ReportReason.allCases) { reason in
                Button(reason.label) { Task { await report(reason) } }
            }
        } message: {
            Text("Reports are private. \(profile.name) won't know who sent it.")
        }
        .confirmationDialog("Block \(profile.name)?", isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Block", role: .destructive) {
                Task {
                    if await social.block(profile.userId) {
                        ToastCenter.shared.show("Blocked \(profile.name)")
                        dismiss()
                    }
                }
            }
        } message: {
            Text("You won't see each other anywhere in Avalon, and any friendship or request between you ends.")
        }
    }

    private func report(_ reason: ReportReason) async {
        if let error = await social.report(profile.userId, reason: reason) {
            ToastCenter.shared.show(error)
        } else {
            ToastCenter.shared.show("Thanks. We'll review it.")
        }
    }

    // MARK: - Who they are

    private var header: some View {
        VStack(spacing: 10) {
            AvatarView(url: full?.avatarUrl ?? profile.avatarUrl, name: profile.name, size: 88)
            VStack(spacing: 3) {
                HStack(spacing: 6) {
                    Text(profile.name).font(.ui(size: 24, weight: .bold)).foregroundColor(Mono.text)
                    if profile.isPrivate {
                        Image(systemName: "lock.fill").font(.ui(size: 13)).foregroundColor(Mono.label)
                    }
                }
                Text("@\(profile.username)").font(.ui(size: 14)).foregroundColor(Mono.label)
            }
            if let bio = full?.bio, !bio.isEmpty {
                Text(bio).font(.ui(size: 14)).foregroundColor(Mono.label).multilineTextAlignment(.center)
            }
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private var actions: some View {
        switch social.relation(to: profile.userId) {
        case .none:
            Button("Add friend") { Haptics.tap(); Task { await social.sendRequest(to: profile.userId) } }
                .buttonStyle(BentoCapsuleButtonStyle(solid: true, height: 50))
        case .requestSent:
            Button("Cancel request") { Task { await social.removeFriendship(with: profile.userId) } }
                .buttonStyle(BentoCapsuleButtonStyle(solid: false, height: 48))
        case .requestReceived(let friendship):
            HStack(spacing: 10) {
                Button("Decline") { Task { await social.removeFriendship(friendship) } }
                    .buttonStyle(BentoCapsuleButtonStyle(solid: false, height: 50))
                Button("Accept") { Haptics.success(); Task { await social.accept(friendship) } }
                    .buttonStyle(BentoCapsuleButtonStyle(solid: true, height: 50))
            }
        case .friend:
            HStack(spacing: 10) {
                Button { confirmRemove = true } label: {
                    Label("Friends", systemImage: "checkmark")
                }
                .buttonStyle(BentoCapsuleButtonStyle(solid: false, height: 50))
                .accessibilityHint("Remove friend")
                if social.canSend {
                    Button { Haptics.tap(); sending = true } label: { Label("Send a meal", systemImage: "paperplane") }
                        .buttonStyle(BentoCapsuleButtonStyle(solid: true, height: 50))
                }
            }
        }
    }

    // MARK: - Meals sent between you

    @ViewBuilder private var exchanged: some View {
        let sent = social.sentMeals(with: profile.userId)
        if !sent.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Between you").font(.mono(12, .semibold)).tracking(0.9).textCase(.uppercase).foregroundColor(Mono.label)
                    .accessibilityAddTraits(.isHeader)
                ForEach(sent.prefix(10)) { meal in SentMealCard(meal: meal) { logging = .init(text: $0) } }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Their day (what they share of it)

    private func daySection(_ full: PublicProfile) -> some View {
        VStack(spacing: 14) {
            HStack {
                Button { withAnimation(Motion.small) { dayOffset -= 1 } } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Previous day")
                Spacer()
                Text(dayLabel).font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
                    .contentTransition(.opacity)
                Spacer()
                Button { withAnimation(Motion.small) { dayOffset += 1 } } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Next day")
                .disabled(dayOffset >= 0)
                .opacity(dayOffset >= 0 ? 0.3 : 1)
            }
            .font(.ui(size: 14, weight: .semibold))
            .foregroundColor(Mono.text)

            if meals.isEmpty && goals.isEmpty {
                Text(isLoading ? "Loading…" : dayFailed ? "Couldn't load this day" : "Nothing shared for this day")
                    .font(.ui(size: 14)).foregroundColor(Mono.label)
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
            } else {
                if !goals.isEmpty {
                    FlowLayout(spacing: 8) {
                        ForEach(goals) { goal in
                            HStack(spacing: 7) {
                                Image(systemName: goal.icon).font(.ui(size: 12, weight: .medium)).foregroundColor(.vitalisLime)
                                Text(goal.title).font(.ui(size: 13, weight: .semibold)).foregroundColor(Mono.text)
                            }
                            .padding(.horizontal, 12).frame(minHeight: 34)
                            .overlay { Capsule().strokeBorder(Color.vitalisLime.opacity(0.45), lineWidth: 1) }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Goal done: \(goal.title)")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(spacing: 0) {
                    ForEach(meals) { MealLine(meal: $0) }
                }
            }
        }
        .padding(18)
        .vitalisGlass(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private var dayLabel: String {
        if dayOffset == 0 { return "Today" }
        if dayOffset == -1 { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month().day())
    }

    // MARK: - Loading

    private func load() async {
        isLoading = true
        full = await social.fullProfile(profile.userId)
        await loadDay()
        isLoading = false
    }

    private func loadDay() async {
        guard isFriend, let full else { meals = []; goals = []; return }
        let asked = dayOffset
        async let ate = full.sharesMeals ? social.meals(for: profile.userId, on: day) : []
        async let met = full.sharesGoals ? social.goals(for: profile.userId, on: day) : []
        let (loadedMeals, loadedGoals) = (await ate, await met)
        guard !Task.isCancelled, asked == dayOffset else { return }
        withAnimation(Motion.small) {
            meals = loadedMeals ?? []
            goals = loadedGoals ?? []
            dayFailed = loadedMeals == nil || loadedGoals == nil
        }
    }
}

private struct MealLine: View {
    let meal: SharedMeal
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(meal.foodName).font(.ui(size: 15, weight: .medium)).foregroundColor(Mono.text).lineLimit(2)
            Spacer()
            Text(meal.eatenAt.formatted(date: .omitted, time: .shortened)).font(.ui(size: 13)).foregroundColor(Mono.label)
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }
}
