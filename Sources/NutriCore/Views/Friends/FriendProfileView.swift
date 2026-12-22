import SwiftUI

/// Someone's profile: who they are and what you are to each other, then (for friends) their trophies: last week's
/// in 3D, the tiers they've won over the last twelve weeks, and each week's score. Their meals follow when they
/// share them. Report and Block are always in the "…" menu.
struct FriendProfileView: View {
    let profile: BasicProfile
    @StateObject private var social = SocialService.shared
    @State private var full: PublicProfile?
    @State private var meals: [SharedMeal] = []
    @State private var trophies: [WeeklyTrophy] = []
    @State private var trophyScene: TrophyScene?
    @State private var onScreen = false
    @State private var dayOffset = 0 // 0 = today, -1 = yesterday...
    @State private var isLoading = true
    @State private var trophiesFailed = false
    @State private var mealsFailed = false
    @State private var confirmRemove = false
    @State private var confirmBlock = false
    @State private var choosingReportReason = false
    @Environment(\.dismiss) private var dismiss

    private var day: Date { Calendar.current.date(byAdding: .day, value: dayOffset, to: .now) ?? .now }
    private var summary: DaySummary { DaySummary(meals: meals) }
    private var isFriend: Bool { if case .friend = social.relation(to: profile.userId) { return true } else { return false } }
    private var latest: WeeklyTrophy? { trophies.first }

    var body: some View {
        ZStack {
            AppBackdrop()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 20) {
                    header
                    actions
                    if isFriend {
                        trophySection
                        if let full, full.mealVisibility != .nobody { daySection }
                    } else if !isLoading {
                        EmptyState(icon: "lock.fill", title: "Become friends to see their trophies",
                                   message: "Once they accept, you'll see each other's weekly trophies.", compact: true)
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
        .task(id: dayOffset) { await loadMeals() }
        .task { if trophyScene == nil { trophyScene = await TrophyScene.load() } }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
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
            Button { confirmRemove = true } label: {
                Label("Friends", systemImage: "checkmark")
            }
            .buttonStyle(BentoCapsuleButtonStyle(solid: false, height: 46))
            .accessibilityHint("Remove friend")
        }
    }

    // MARK: - Trophies

    @ViewBuilder
    private var trophySection: some View {
        if let latest {
            VStack(spacing: 6) {
                ZStack {
                    // The tier's metal as a soft light behind the cup.
                    RadialGradient(colors: [latest.award.colors.light.opacity(0.22), .clear], center: .center,
                                   startRadius: 10, endRadius: 170)
                    if let trophyScene {
                        TrophyView(scene: trophyScene, tier: latest.award, active: onScreen)
                            .transition(.opacity)
                    }
                }
                .frame(height: 250)
                .animation(.easeOut(duration: 0.5), value: trophyScene != nil)
                .accessibilityHidden(true)

                Text(latest.award == .none ? "No trophy" : "\(latest.award.title) week")
                    .font(.mono(12, .semibold)).tracking(2.4).textCase(.uppercase)
                    .foregroundStyle(LinearGradient(colors: [latest.award.colors.light, latest.award.colors.dark],
                                                    startPoint: .top, endPoint: .bottom))
                Text("Scored \(latest.score)").font(.ui(size: 28, weight: .bold)).foregroundColor(Mono.text)
                Text(weekCaption(latest)).font(.ui(size: 14)).foregroundColor(Mono.label)
            }
            .accessibilityElement(children: .combine)
            cabinet
        } else if trophiesFailed {
            VStack(spacing: 14) {
                EmptyState(icon: "wifi.exclamationmark", title: "Couldn't load trophies",
                           message: "Check your connection and try again.", compact: true)
                Button("Try again") { Task { await load() } }
                    .buttonStyle(BentoCapsuleButtonStyle(solid: false, height: 46))
            }
        } else if !isLoading {
            EmptyState(icon: "trophy", title: "No trophies yet",
                       message: "\(profile.name)'s trophies show here after their first full week of logging.", compact: true)
        }
    }

    private func weekCaption(_ t: WeeklyTrophy) -> String {
        let when = t.monday.map { "Week of \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? "Last week"
        return "\(when) · \(t.loggedDays) of 7 days logged"
    }

    /// The tiers won over the weeks shown, then each week's trophy and score, oldest on the left.
    private var cabinet: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Trophy cabinet").font(.ui(size: 17, weight: .semibold)).foregroundColor(Mono.text)
                Spacer()
                Text("Last \(trophies.count) weeks").font(.mono(11, .semibold)).tracking(0.8).textCase(.uppercase)
                    .foregroundColor(Mono.label)
            }
            HStack(spacing: 0) {
                ForEach([AwardTier.diamond, .gold, .silver, .bronze], id: \.self) { tier in
                    let n = trophies.filter { $0.award == tier }.count
                    VStack(spacing: 6) {
                        TrophyBadge(tier: tier, size: 26).opacity(n == 0 ? 0.35 : 1)
                        Text("\(n)").font(.ui(size: 18, weight: .bold).monospacedDigit()).foregroundColor(Mono.text)
                        Text(tier.title).font(.mono(10, .semibold)).tracking(0.6).textCase(.uppercase)
                            .foregroundColor(Mono.label)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(n) \(tier.title.lowercased())")
                }
            }
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(trophies.reversed()) { week in
                    VStack(spacing: 5) {
                        TrophyBadge(tier: week.award, size: 15)
                        Text("\(week.score)").font(.ui(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundColor(week.award == .none ? Mono.label : Mono.text)
                        Text(week.monday.map { $0.formatted(.dateTime.day()) } ?? "")
                            .font(.mono(9)).foregroundColor(Mono.label)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(week.monday.map { "Week of \($0.formatted(.dateTime.month().day()))" } ?? "A week"), \(week.award == .none ? "no trophy" : week.award.title.lowercased()), scored \(week.score)")
                }
            }
        }
        .padding(18)
        .vitalisGlass(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    // MARK: - Their meals (when they share them)

    private var daySection: some View {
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

            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text("\(Int(summary.calories))")
                    .font(.ui(size: 30, weight: .bold).monospacedDigit())
                    .foregroundColor(Mono.text)
                    .contentTransition(.numericText())
                Text("kcal").font(.ui(size: 14)).foregroundColor(Mono.label)
                Spacer()
                macro("P", summary.protein)
                macro("C", summary.carbs)
                macro("F", summary.fat)
            }
            .animation(Motion.page, value: summary.calories)

            if meals.isEmpty {
                Text(isLoading ? "Loading…" : mealsFailed ? "Couldn't load this day" : "Nothing logged this day")
                    .font(.ui(size: 13)).foregroundColor(Mono.label)
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
            } else {
                VStack(spacing: 0) {
                    ForEach(meals) { MealLine(meal: $0) }
                }
            }
        }
        .padding(18)
        .vitalisGlass(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func macro(_ letter: String, _ grams: Double) -> some View {
        Text("\(letter) \(Int(grams))g").font(.ui(size: 13, weight: .medium).monospacedDigit()).foregroundColor(Mono.label)
            .padding(.leading, 8)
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
        if isFriend {
            let loaded = await social.trophies(for: profile.userId)
            trophiesFailed = loaded == nil
            if let loaded { trophies = loaded }
        } else {
            trophies = []; trophiesFailed = false
        }
        await loadMeals()
        isLoading = false
    }

    private func loadMeals() async {
        guard isFriend, let full, full.mealVisibility != .nobody else { meals = []; return }
        let asked = dayOffset
        let loaded = await social.meals(for: profile.userId, on: day)
        guard !Task.isCancelled, asked == dayOffset else { return }
        meals = loaded ?? []
        mealsFailed = loaded == nil
    }
}

private struct MealLine: View {
    let meal: SharedMeal
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(meal.foodName.capitalized).font(.ui(size: 14, weight: .semibold)).foregroundColor(Mono.text).lineLimit(1)
                Text("\(meal.eatenAt.formatted(date: .omitted, time: .shortened)) · P \(Int(meal.protein))g · C \(Int(meal.carbohydrates))g · F \(Int(meal.totalFat))g")
                    .font(.ui(size: 12)).foregroundColor(Mono.label)
            }
            Spacer()
            Text("\(Int(meal.calories)) kcal").font(.ui(size: 13, weight: .bold)).foregroundColor(Mono.text)
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
    }
}
