import SwiftUI

struct FriendProfileView: View {
    let profile: BasicProfile
    @StateObject private var social = SocialService.shared
    @State private var full: PublicProfile?
    @State private var meals: [SharedMeal] = []
    @State private var dayOffset = 0 // 0 = today, -1 = yesterday...
    @State private var isLoading = true
    @State private var confirmRemove = false
    @State private var confirmBlock = false
    @State private var choosingReportReason = false
    @Environment(\.dismiss) private var dismiss

    private var day: Date { Calendar.current.date(byAdding: .day, value: dayOffset, to: .now) ?? .now }
    private var summary: DaySummary { DaySummary(meals: meals) }
    private var isFriend: Bool { if case .friend = social.relation(to: profile.userId) { return true } else { return false } }

    var body: some View {
        ZStack {
            AppBackdrop()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    header
                    actions
                    if let full {
                        if full.mealVisibility == .nobody {
                            note(icon: "eye.slash", text: "\(profile.name) keeps their meals private.")
                        } else {
                            daySection
                        }
                    } else if !isLoading {
                        note(icon: "lock.fill", text: "This profile is private. Become friends to see their activity.")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 110)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onChange(of: dayOffset) { _, _ in Task { await loadMeals() } }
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
            Text("You won't see each other anywhere in Vitalis, and any friendship or request between you ends.")
        }
    }

    private func report(_ reason: ReportReason) async {
        if let error = await social.report(profile.userId, reason: reason) {
            ToastCenter.shared.show(error)
        } else {
            ToastCenter.shared.show("Thanks. We'll review it.")
        }
    }

    // MARK: - Sections

    private var header: some View {
        VStack(spacing: 10) {
            AvatarView(url: full?.avatarUrl ?? profile.avatarUrl, name: profile.name, size: 92)
            VStack(spacing: 3) {
                HStack(spacing: 6) {
                    Text(profile.name).font(.ui(size: 22, weight: .bold)).foregroundColor(.ncPrimary)
                    if profile.isPrivate {
                        Image(systemName: "lock.fill").font(.ui(size: 13)).foregroundColor(.ncSecondary)
                    }
                }
                Text("@\(profile.username)").font(.ui(size: 13)).foregroundColor(.ncSecondary)
            }
            if let bio = full?.bio, !bio.isEmpty {
                Text(bio).font(.ui(size: 14)).foregroundColor(.ncSecondary).multilineTextAlignment(.center)
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var actions: some View {
        switch social.relation(to: profile.userId) {
        case .none:
            Button("Add friend") { Task { await social.sendRequest(to: profile.userId) } }
                .buttonStyle(PrimaryButtonStyle(height: 50))
        case .requestSent:
            Button("Cancel request") { Task { await social.removeFriendship(with: profile.userId) } }
                .buttonStyle(SecondaryButtonStyle(height: 46))
        case .requestReceived(let friendship):
            HStack(spacing: 10) {
                Button("Decline") { Task { await social.removeFriendship(friendship) } }
                    .buttonStyle(SecondaryButtonStyle(height: 46))
                Button("Accept") { Task { await social.accept(friendship) } }
                    .buttonStyle(PrimaryButtonStyle(height: 50))
            }
        case .friend:
            Button { confirmRemove = true } label: {
                Label("Friends", systemImage: "checkmark")
            }
            .buttonStyle(SecondaryButtonStyle(height: 46))
        }
    }

    private var daySection: some View {
        VStack(spacing: 14) {
            HStack {
                Button { withAnimation(Motion.small) { dayOffset -= 1 } } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Previous day")
                Spacer()
                Text(dayLabel).font(.ui(size: 15, weight: .semibold)).foregroundColor(.ncPrimary)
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
            .foregroundColor(.ncPrimary)

            VStack(spacing: 14) {
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    Text("\(Int(summary.calories))")
                        .font(.ui(size: 34, weight: .bold).monospacedDigit())
                        .foregroundColor(.ncPrimary)
                        .contentTransition(.numericText())
                    Text("kcal").font(.ui(size: 14)).foregroundColor(.ncSecondary)
                    Spacer()
                }
                HStack(spacing: 8) {
                    MacroChip(label: "Protein", value: summary.protein, tint: .ncPrimary)
                    MacroChip(label: "Carbs", value: summary.carbs, tint: .ncGreen)
                    MacroChip(label: "Fat", value: summary.fat, tint: .ncOrange)
                }
            }
            .padding(.vertical, 16)
            .overlay(alignment: .bottom) { Hairline(opacity: 0.12) }
            .animation(Motion.page, value: summary.calories)

            if meals.isEmpty {
                Text(isLoading ? "Loading…" : "Nothing logged this day")
                    .font(.ui(size: 13)).foregroundColor(.ncSecondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 24)
            } else {
                VStack(spacing: 8) {
                    ForEach(meals) { MealLine(meal: $0) }
                }
            }
        }
    }

    private func note(icon: String, text: String) -> some View {
        EmptyState(icon: icon, title: text, message: "", compact: true)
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
        await loadMeals()
        isLoading = false
    }

    private func loadMeals() async {
        guard let full, full.mealVisibility != .nobody else { meals = []; return }
        meals = await social.meals(for: profile.userId, on: day)
    }
}

private struct MacroChip: View {
    let label: String
    let value: Double
    let tint: Color
    var body: some View {
        VStack(spacing: 3) {
            Text("\(Int(value))g").font(.ui(size: 15, weight: .bold).monospacedDigit()).foregroundColor(.ncPrimary)
            HStack(spacing: 4) {
                Circle().fill(tint).frame(width: 6, height: 6)
                Text(label).font(.ui(size: 12)).foregroundColor(.ncSecondary)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 10)
    }
}

private struct MealLine: View {
    let meal: SharedMeal
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(meal.foodName.capitalized).font(.ui(size: 14, weight: .semibold)).foregroundColor(.ncPrimary).lineLimit(1)
                Text("\(meal.eatenAt.formatted(date: .omitted, time: .shortened)) · P \(Int(meal.protein))g · C \(Int(meal.carbohydrates))g · F \(Int(meal.totalFat))g")
                    .font(.ui(size: 12)).foregroundColor(.ncSecondary)
            }
            Spacer()
            Text("\(Int(meal.calories)) kcal").font(.ui(size: 13, weight: .bold)).foregroundColor(.ncPrimary)
        }
        .padding(.vertical, 16)
        .overlay(alignment: .bottom) { Hairline(opacity: 0.12) }
    }
}
