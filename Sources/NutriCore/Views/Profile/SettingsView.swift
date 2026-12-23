import SwiftUI
import StoreKit
import SwiftData
import WidgetKit

struct SettingsView: View {
    /// Friends is hidden for now, so its privacy settings are too.
    private static let showsSocial = SocialService.isEnabled
    @AppStorage("isHapticsEnabled") private var isHapticsEnabled = true
    @AppStorage(BrandSound.enabledKey) private var isSoundEnabled = false
    @AppStorage(DailyBriefGate.enabledKey) private var isBriefEnabled = true
    @State private var eveningReminder = Reminders.isOn(.eveningLog)
    @State private var morningReminder = Reminders.isOn(.morningSun)
    @State private var goalCheckIn = GoalNudge.isOn
    @State private var reminderDenied = false
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @State private var legalDocument: LegalDocument?
    @State private var showManageSubscriptions = false
    @State private var showPaywall = false
    @State private var showPayment = false
    @State private var showLegal = false
    @State private var showSetup = false
    @State private var showRecurring = false
    @State private var showLanguage = false
    @State private var showResetLayout = false
    @State private var layoutCustomised = HomeLayout.isCustomised
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.system.rawValue
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @StateObject private var subManager = SubscriptionManager.shared
    @StateObject private var social = SocialService.shared
    @StateObject private var auth = AuthManager.shared

    @State private var showEmailAlert = false
    @State private var newEmail = ""
    @State private var emailMessage: String?
    @State private var showSignOutConfirm = false
    @State private var showDeleteConfirm = false
    @State private var isDeleting = false
    @State private var deleteError: String?
    @AppStorage(PlateSize.storageKey) private var plateCm = 0.0
    @State private var showForgetConfirm = false
    @State private var showUnits = false
    @AppStorage(Units.storageKey) private var unitSystem = Units.automatic.rawValue

    /// How far off photo weights have been against the person's scale, once they've weighed some.
    private var scanFooter: String {
        guard let a = PortionLearning.accuracy() else {
            return String(localized: "Tick \"I weighed these\" when you log a weighed meal, and estimates learn from it.")
        }
        let ai = Int((a.ai * 100).rounded()), app = Int((a.app * 100).rounded())
        return String(localized: "On \(a.foods) weighed foods, photo estimates were off by \(ai)% on their own and \(app)% after learning your portions (median).")
    }

    private var recurringSubtitle: String {
        let count = RecurringMeals.load().filter(\.isOn).count
        return count == 0 ? String(localized: "Meals that log themselves on set days")
                          : String(localized: "\(count) on")
    }

    var body: some View {
        ZStack {
            AppBackdrop()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    header

                    // ── Membership: the card's state at a glance, tapping through to Payment ───────
                    membership

                    // ── Account ─────────────────────────────────────────────
                    SettingsSection(title: "Account") {
                        if let profile = social.myProfile {
                            NavigationLink(destination: EditProfileView()) {
                                HStack(spacing: 16) {
                                    AvatarView(url: profile.avatarUrl, name: profile.name, size: 52)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(profile.name).font(.ui(size: 17, weight: .semibold)).foregroundColor(Mono.text)
                                        Text("@\(profile.username)").font(.ui(size: 13)).foregroundColor(Mono.label)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.ui(size: 12, weight: .semibold)).foregroundColor(Mono.label)
                                }
                                .padding(.vertical, 12)
                            }
                            .buttonStyle(SmoothButtonStyle())
                            SettingsDivider()
                        }
                        if !auth.isGuest {
                        SettingsRow(icon: "envelope", title: "Email", subtitle: auth.currentEmail ?? "Not signed in") {
                            newEmail = auth.currentEmail ?? ""
                            showEmailAlert = true
                        }
                        if let emailMessage {
                            Text(emailMessage).font(.ui(size: 13)).foregroundColor(.ncSecondary)
                                .padding(.bottom, 12)
                        }
                        SettingsDivider()
                        }
                        // Opens setup right here (signed in or guest) and updates the same profile.
                        SettingsRow(icon: "arrow.counterclockwise", title: "Redo setup", subtitle: "Run the profile setup again",
                                    showsChevron: true) {
                            showSetup = true
                        }
                        SettingsDivider()
                        if auth.isGuest {
                            // A guest has no account to leave: this goes to the sign-in screen, keeping what's logged.
                            SettingsRow(icon: "person.crop.circle.badge.plus", title: "Sign in",
                                        subtitle: "Log in or create an account",
                                        showsChevron: true) {
                                Task { await auth.signOut() }
                            }
                        } else {
                            SettingsRow(icon: "rectangle.portrait.and.arrow.right", title: "Sign out", subtitle: nil) {
                                showSignOutConfirm = true
                            }
                        }
                    }

                    // ── Privacy ─────────────────────────────────────────────
                    // Friends' meal and profile visibility.
                    if Self.showsSocial, let profile = social.myProfile {
                        SettingsSection(title: "Privacy", footer: privacyFooter(profile)) {
                            SettingsToggleRow(icon: "lock", title: "Private profile",
                                              subtitle: "Only friends can see your bio and activity",
                                              isOn: Binding(get: { profile.isPrivate },
                                                            set: { update(profile, isPrivate: $0) }))
                            SettingsDivider()
                            HStack(spacing: 12) {
                                SettingsIcon(name: "fork.knife")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Who can see my meals").font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
                                    Text("Food names and times, never calories").font(.ui(size: 12)).foregroundColor(Mono.label)
                                }
                                Spacer()
                                Menu {
                                    Picker("Meals visible to", selection: Binding(get: { profile.mealVisibility },
                                                                                  set: { update(profile, visibility: $0) })) {
                                        ForEach(MealVisibility.allCases) { Text($0.title).tag($0) }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(profile.mealVisibility.title)
                                        Image(systemName: "chevron.up.chevron.down").font(.ui(size: 11))
                                    }
                                    .font(.ui(size: 14, weight: .medium))
                                    .foregroundColor(.ncSecondary)
                                }
                            }
                            .padding(.vertical, 12)
                            if social.canSend {
                                SettingsDivider()
                                SettingsToggleRow(icon: "target", title: "Share goals I hit",
                                                  subtitle: "Friends see the goal's name, not the amount",
                                                  isOn: Binding(get: { profile.sharesGoals },
                                                                set: { update(profile, goals: $0 ? .friends : .nobody) }))
                            }
                        }
                    }

                    // ── Photo scans: scale reference and what the app has learned ───────────
                    SettingsSection(title: "Photo scans", footer: scanFooter) {
                        HStack(spacing: 12) {
                            SettingsIcon(name: "circle.dashed")
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Your plate size").font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
                                Text("Measured across, for scale").font(.ui(size: 12)).foregroundColor(Mono.label)
                            }
                            Spacer()
                            Menu {
                                Picker("Plate size", selection: $plateCm) {
                                    Text("Not set").tag(0.0)
                                    ForEach(PlateSize.options, id: \.self) { Text(PlateSize.label($0)).tag($0) }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(PlateSize.label(plateCm > 0 ? plateCm : nil))
                                    Image(systemName: "chevron.up.chevron.down").font(.ui(size: 11))
                                }
                                .font(.ui(size: 14, weight: .medium))
                                .foregroundColor(.ncSecondary)
                            }
                        }
                        .padding(.vertical, 12)
                        SettingsDivider()
                        SettingsRow(icon: "arrow.uturn.backward", title: "Forget learned portions",
                                    subtitle: "Start photo estimates fresh") {
                            showForgetConfirm = true
                        }
                    }

                    // ── Preferences: feel and reminders together ────────────
                    SettingsSection(title: "Preferences",
                                    footer: reminderDenied ? "Notifications are off for Avalon. Turn them on in iOS Settings to use reminders." : nil) {
                        SettingsToggleRow(icon: "waveform.path", title: "Haptic feedback",
                                          subtitle: "Taps and confirmations", isOn: $isHapticsEnabled)
                        SettingsDivider()
                        SettingsToggleRow(icon: "speaker.wave.1", title: "Sounds",
                                          subtitle: "A soft knock when you log or hit a goal", isOn: $isSoundEnabled)
                        SettingsDivider()
                        SettingsToggleRow(icon: "target", title: "Goal check-in",
                                          subtitle: "6:30 pm · only when goals are left, and which", isOn: $goalCheckIn)
                        SettingsDivider()
                        SettingsToggleRow(icon: "fork.knife", title: "Evening log",
                                          subtitle: "8 pm · log today's meals and water", isOn: $eveningReminder)
                        SettingsDivider()
                        SettingsToggleRow(icon: "sun.horizon", title: "Morning light",
                                          subtitle: "8 am · a nudge to get outside", isOn: $morningReminder)
                    }
                    // One alert an evening: turning either on turns the other off.
                    .onChange(of: goalCheckIn) { _, on in
                        if on, eveningReminder { eveningReminder = false }
                        Task { if !(await GoalNudge.set(on: on)) { goalCheckIn = false; reminderDenied = true } }
                    }
                    .onChange(of: eveningReminder) { _, on in
                        if on, goalCheckIn { goalCheckIn = false }
                        Task { if !(await Reminders.set(.eveningLog, on: on)) { eveningReminder = false; reminderDenied = true } }
                    }
                    .onChange(of: morningReminder) { _, on in
                        Task { if !(await Reminders.set(.morningSun, on: on)) { morningReminder = false; reminderDenied = true } }
                    }

                    // ── Meals, Home and language ────────────
                    SettingsSection(title: "Home & meals") {
                        SettingsToggleRow(icon: "trophy", title: "Daily brief",
                                          subtitle: "Your week, on the first open of each day", isOn: $isBriefEnabled)
                        SettingsDivider()
                        SettingsRow(icon: "hand.tap", title: "Take the tour", subtitle: "A one-minute look around the app",
                                    showsChevron: true) {
                            dismiss()
                            // Once Settings has slid away.
                            Task { try? await Task.sleep(for: .seconds(0.6)); AppTour.shared.start() }
                        }
                        SettingsDivider()
                        SettingsRow(icon: "arrow.triangle.2.circlepath", title: "Recurring meals",
                                    subtitle: recurringSubtitle, showsChevron: true) {
                            showRecurring = true
                        }
                        SettingsDivider()
                        SettingsRow(icon: "ruler", title: "Units", subtitle: Units(rawValue: unitSystem)?.title ?? Units.automatic.title,
                                    showsChevron: true) { showUnits = true }
                        SettingsDivider()
                        SettingsRow(icon: "globe", title: "Language",
                                    subtitle: (AppLanguage(rawValue: languageCode) ?? .system).nativeName, showsChevron: true) {
                            showLanguage = true
                        }
                        SettingsDivider()
                        SettingsRow(icon: "square.grid.2x2", title: "Reset Home layout",
                                    subtitle: layoutCustomised ? "Put Home's tiles back in their original order"
                                                               : "Home is in its original order. Touch and hold a tile to move it",
                                    enabled: layoutCustomised) {
                            showResetLayout = true
                        }
                    }
                    .onAppear { layoutCustomised = HomeLayout.isCustomised }
                    .confirmationDialog("Units", isPresented: $showUnits, titleVisibility: .visible) {
                        ForEach(Units.allCases) { choice in Button(choice.title) { unitSystem = choice.rawValue } }
                    } message: {
                        Text("For weight, height and distance. Food stays in grams.")
                    }
                    .confirmationDialog("Reset Home layout?", isPresented: $showResetLayout, titleVisibility: .visible) {
                        Button("Reset layout", role: .destructive) {
                            Haptics.success()
                            HomeLayout.reset()
                            withAnimation(Motion.small) { layoutCustomised = false }
                            ToastCenter.shared.show(String(localized: "Home layout reset"), branded: true)
                        }
                    } message: {
                        Text("Home's tiles go back to their original order.")
                    }

                    // App icons are hidden for now (AppIconPicker stays in the code).

                    // ── More: the legal pages, then the one destructive action, last ──
                    SettingsSection(title: "More") {
                        SettingsRow(icon: "doc.text", title: "Legal & support",
                                    subtitle: "Privacy, terms, health & safety, contact", showsChevron: true) {
                            showLegal = true
                        }
                        SettingsDivider()
                        SettingsRow(icon: "trash", title: auth.isGuest ? "Erase my data" : "Delete account",
                                    subtitle: auth.isGuest ? "Permanently erase everything on this iPhone" : "Permanently erase your account and data",
                                    destructive: true, enabled: !isDeleting) {
                            showDeleteConfirm = true
                        }
                        if let deleteError {
                            Text(deleteError).font(.ui(size: 13)).foregroundColor(.ncEmber)
                                .padding(.bottom, 12)
                        }
                    }

                    Text("Avalon · Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")")
                        .font(.ui(size: 12)).foregroundColor(Mono.label)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 100)
                }
                .padding(.horizontal, Bento.margin)
                .padding(.top, 8)
            }
            .glassLightFollowsScroll()
        }
        .navigationBarHidden(true)
        .alert("Change email", isPresented: $showEmailAlert) {
            TextField("New email", text: $newEmail).textInputAutocapitalization(.never).keyboardType(.emailAddress)
            Button("Cancel", role: .cancel) {}
            Button("Send confirmation") {
                Task {
                    emailMessage = await auth.updateEmail(newEmail) ?? "Check \(newEmail) to confirm the change."
                }
            }
        } message: {
            Text("We'll email a confirmation link to the new address.")
        }
        .sheet(item: $legalDocument) { LegalView(document: $0) }
        .navigationDestination(isPresented: $showPayment) { PaymentView().pushedScreen() }
        .navigationDestination(isPresented: $showLegal) { LegalHubView().pushedScreen() }
        .navigationDestination(isPresented: $showSetup) { ProfileSetupView().pushedScreen() }
        .navigationDestination(isPresented: $showRecurring) { RecurringMealsView().pushedScreen() }
        .navigationDestination(isPresented: $showLanguage) { LanguageSettingsView().pushedScreen() }
        .sheet(isPresented: $showPaywall) {
            PaywallView(onNotNow: { showPaywall = false }, showsAccountButton: false)
        }
        .manageSubscriptionsSheet(isPresented: $showManageSubscriptions)
        .onChange(of: showManageSubscriptions) { _, shown in
            if !shown { Task { await subManager.refreshEntitlement() } }
        }
        .confirmationDialog("Forget learned portions?", isPresented: $showForgetConfirm, titleVisibility: .visible) {
            Button("Forget", role: .destructive) {
                PortionLearning.reset()
                MealMemory.reset()
            }
        } message: {
            Text("Photo scans go back to the AI's own estimates. Your logged meals stay.")
        }
        .confirmationDialog("Sign out of Avalon?", isPresented: $showSignOutConfirm, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await auth.signOut() } }
        } message: {
            Text("Your meals stay on this iPhone, hidden until you sign back in.")
        }
        .alert(auth.isGuest ? "Erase your data?" : "Delete your account?", isPresented: $showDeleteConfirm) {
            Button("Cancel", role: .cancel) {}
            Button(auth.isGuest ? "Erase" : "Delete forever", role: .destructive) { Task { await deleteAccount() } }
        } message: {
            Text(auth.isGuest ? "This permanently erases your meals, goals and settings from this iPhone. It can't be undone."
                 : "This permanently erases your account and everything logged on this iPhone. It can't be undone. An App Store subscription isn't cancelled by this; cancel it in your Apple ID settings.")
        }
    }

    // MARK: - Pieces

    /// Vitalis Pro as a tile: the rune, whether you're a member and until when (or the plans' price), and Restore.
    private var membership: some View {
        let monthly = subManager.priceLabel(for: .monthly)
        let subtitle: String = {
            if subManager.isSubscribed {
                if let end = subManager.expirationDate { return "Active · renews \(end.formatted(date: .abbreviated, time: .omitted))" }
                return "Active"
            }
            return monthly.isEmpty ? "Plans and payment" : "From \(monthly)"
        }()
        return VStack(alignment: .leading, spacing: 0) {
            Button { showPayment = true } label: {
                HStack(spacing: 16) {
                    AlgizMark().fill(Color.vitalisLime).frame(width: 24, height: 30)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(subManager.isSubscribed ? "Avalon Pro" : "Get Avalon Pro")
                            .font(.ui(size: 20, weight: .bold)).foregroundColor(Mono.text)
                        Text(subtitle).font(.ui(size: 13)).foregroundColor(Mono.label)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.ui(size: 13, weight: .semibold)).foregroundColor(Mono.label)
                }
                .frame(minHeight: 64)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(subManager.isSubscribed ? "Avalon Pro, \(subtitle)" : "Get Avalon Pro, \(subtitle)")
            SettingsDivider().padding(.vertical, 6)
            SettingsRow(icon: "arrow.clockwise", title: "Restore purchases",
                        subtitle: "Bought Pro on another device or Apple Account", enabled: !subManager.isWorking) {
                Task { await subManager.restorePurchases() }
            }
            if let error = subManager.errorMessage {
                Text(error).font(.ui(size: 13)).foregroundColor(.ncEmber).padding(.bottom, 8)
            }
        }
        .bentoTile(padding: 18, art: .sprig)
        .task { if subManager.products.isEmpty { await subManager.loadProducts() } }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.bentoRound)
                .accessibilityLabel("Back")
            Text("Settings").font(.bentoTitle).foregroundColor(Mono.text)
                .accessibilityAddTraits(.isHeader)
            Spacer()
        }
    }

    private func privacyFooter(_ profile: PublicProfile) -> String {
        switch profile.mealVisibility {
        case .nobody: return "Friends can see your profile but none of your meals."
        case .friends: return "Your friends can see the foods you log."
        case .everyone: return profile.isPrivate
            ? "Only friends see your meals while your profile is private."
            : "Anyone on Avalon can see the foods you log."
        }
    }

    private func update(_ profile: PublicProfile, isPrivate: Bool? = nil, visibility: MealVisibility? = nil,
                        goals: GoalVisibility? = nil) {
        Haptics.selection()
        Task {
            await social.saveProfile(.init(
                displayName: profile.displayName, username: profile.username, bio: profile.bio,
                isPrivate: isPrivate ?? profile.isPrivate, mealVisibility: visibility ?? profile.mealVisibility, goalVisibility: goals))
        }
    }

    private func open(_ str: String) {
        guard let url = URL(string: str) else { return }
        UIApplication.shared.open(url)
    }

    private func deleteAccount() async {
        isDeleting = true
        deleteError = nil
        defer { isDeleting = false }
        if let error = await auth.deleteAccount() {
            deleteError = error
            return
        }
    }
}

// MARK: - Building blocks

/// A group of settings: a label, then its rows in one glass tile, and an optional note under it.
struct SettingsSection<Content: View>: View {
    let title: String
    var footer: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LocalizedStringKey(title)).font(.bentoLabel).foregroundColor(Mono.label).padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }
                .bentoTile(padding: 16)
            if let footer {
                Text(footer).font(.ui(size: 12)).foregroundColor(Mono.label).lineSpacing(2)
                    .padding(.horizontal, 4)
            }
        }
    }
}

private struct SettingsDivider: View {
    var body: some View { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
}

/// The row's icon in a small glass circle.
private struct SettingsIcon: View {
    let name: String
    var destructive = false
    var body: some View {
        Group {
            if name.hasPrefix("asset:") {
                // A drawn icon from the asset catalog (e.g. Raw's steak).
                Image(String(name.dropFirst(6))).renderingMode(.template).resizable().scaledToFit()
                    .frame(width: 17, height: 17)
            } else {
                Image(systemName: name).font(.ui(size: 14, weight: .medium))
            }
        }
            .foregroundColor(destructive ? .ncEmber : Mono.text)
            .frame(width: 32, height: 32)
            .background(Circle().fill(Color.white.opacity(0.06)))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
    }
}

private struct SettingsRowLabel: View {
    let icon: String
    let title: String
    let subtitle: String?
    var destructive = false
    var showsChevron = false

    var body: some View {
        HStack(spacing: 14) {
            SettingsIcon(name: icon, destructive: destructive)
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(title)).font(.ui(size: 15, weight: .semibold)).foregroundColor(destructive ? .ncEmber : Mono.text)
                if let subtitle {
                    Text(LocalizedStringKey(subtitle)).font(.ui(size: 12)).foregroundColor(Mono.label)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if showsChevron {
                Image(systemName: "chevron.right").font(.ui(size: 12, weight: .semibold)).foregroundColor(Mono.label)
            }
        }
        .padding(.vertical, 12)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }
}

private struct SettingsRow: View {
    let icon: String
    let title: String
    let subtitle: String?
    var destructive = false
    var showsChevron = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsRowLabel(icon: icon, title: title, subtitle: subtitle, destructive: destructive,
                             showsChevron: showsChevron)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

private struct SettingsToggleRow: View {
    let icon: String
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 14) {
            SettingsIcon(name: icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(title)).font(.ui(size: 15, weight: .semibold)).foregroundColor(Mono.text)
                Text(LocalizedStringKey(subtitle)).font(.ui(size: 12)).foregroundColor(Mono.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn).labelsHidden().tint(.ncMoss)
        }
        .padding(.vertical, 12)
        .frame(minHeight: 56)
    }
}

// MARK: - Legal & support

/// Every policy and the support contact on one page.
struct LegalHubView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var document: LegalDocument?

    var body: some View {
        ZStack {
            AppBackdrop()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(spacing: 12) {
                        Button { dismiss() } label: { Image(systemName: "chevron.left") }
                            .buttonStyle(.bentoRound)
                            .accessibilityLabel("Back")
                        Text("Legal & support").font(.bentoTitle).foregroundColor(Mono.text)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                    }
                    SettingsSection(title: "Policies") {
                        SettingsRow(icon: "lock.shield", title: "Privacy policy", subtitle: "How your data is handled",
                                    showsChevron: true) { document = .privacy }
                        SettingsDivider()
                        SettingsRow(icon: "doc.text", title: "Terms of service", subtitle: "Usage agreement",
                                    showsChevron: true) { document = .terms }
                        SettingsDivider()
                        SettingsRow(icon: "cross.case", title: "Health & safety policy",
                                    subtitle: "Not medical advice; use at your own risk", showsChevron: true) { document = .safety }
                    }
                    SettingsSection(title: "Support") {
                        SettingsRow(icon: "questionmark.circle", title: "Contact support", subtitle: "Report issues and feedback") {
                            if let url = URL(string: "mailto:team@avalon.net") { UIApplication.shared.open(url) }
                        }
                    }
                    if let date = LegalAcceptance.acceptedAt {
                        Text("Agreed \(date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.ui(size: 12)).foregroundColor(Mono.label).padding(.leading, 4)
                    }
                }
                .padding(.horizontal, Bento.margin).padding(.top, 8).padding(.bottom, 120)
            }
        }
        .navigationBarHidden(true)
        .sheet(item: $document) { LegalView(document: $0) }
    }
}

// MARK: - Payment

/// The payment page, opened from Settings › Subscription: the Vitalis card centred on the app's backdrop, with
/// its valid-through date. Without Pro: choose a plan, and
/// subscribe through the App Store. With Pro: the card reads Active and the button manages the subscription.
/// The back button sits bottom left in Liquid Glass.
struct PaymentView: View {
    @StateObject private var subManager = SubscriptionManager.shared
    @StateObject private var social = SocialService.shared
    @Environment(\.dismiss) private var dismiss
    @State private var plan: SubscriptionManager.Plan = .annual
    @State private var showManage = false


    /// With Pro, when the current period ends; without, when the selected plan would run until if started today.
    private var expires: Date? {
        if subManager.isSubscribed { return subManager.expirationDate }
        return Calendar.current.date(byAdding: plan == .annual ? .year : .month, value: 1, to: .now)
    }

    private var expiryLine: String {
        guard let expires else { return "Active" }
        let date = expires.formatted(date: .long, time: .omitted)
        return subManager.isSubscribed ? "Renews or expires on \(date)" : "Starting today, valid through \(date)"
    }

    var body: some View {
        ZStack {
            AppBackdrop()

            VStack(spacing: 18) {
                Text(subManager.isSubscribed ? "Your membership" : "Avalon Pro")
                    .font(.ui(size: 17, weight: .semibold)).foregroundColor(.white)
                    .shadow(color: .black.opacity(0.3), radius: 3)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 8)
                Spacer(minLength: 0)
                VitalisCard(name: social.myProfile?.name ?? "Avalon Member", isPro: subManager.isSubscribed,
                            expires: expires)
                    .padding(.horizontal, 6)
                    // Its own size, always: nothing below (the note's line count changes with the method) may shrink it.
                    .fixedSize(horizontal: false, vertical: true)
                Text(expiryLine).font(.ui(size: 13, weight: .medium)).foregroundColor(.white.opacity(0.85))
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
                checkout
                bottomBar
            }
            .padding(.horizontal, Bento.margin)
        }
        .navigationBarHidden(true)
        .hidesTabBar(true)
        .manageSubscriptionsSheet(isPresented: $showManage)
        .onChange(of: showManage) { _, shown in if !shown { Task { await subManager.refreshEntitlement() } } }
        .task {
            subManager.errorMessage = nil
            if subManager.products.isEmpty { await subManager.loadProducts() }
        }
    }

    // MARK: Checkout

    private var checkout: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !subManager.isSubscribed {
            // Plan.
                HStack(spacing: 8) {
                    ForEach(SubscriptionManager.Plan.allCases.reversed()) { p in
                        let on = plan == p
                        Button {
                            Haptics.selection()
                            withAnimation(Motion.small) { plan = p }
                        } label: {
                            VStack(spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(p.title).font(.ui(size: 15, weight: .semibold))
                                    if p == .annual, let save = subManager.annualSavingsPercent {
                                        Text("-\(save)%").font(.mono(10, .semibold))
                                            .padding(.horizontal, 5).padding(.vertical, 1)
                                            .background(Capsule().fill(Color.ncMoss)).foregroundColor(Mono.onWhite)
                                    }
                                }
                                Text(subManager.priceLabel(for: p).isEmpty ? "—" : subManager.priceLabel(for: p))
                                    .font(.ui(size: 12)).opacity(0.8)
                            }
                            .foregroundColor(on ? Mono.onWhite : .white)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background { if on { Capsule().fill(Color.white) } }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(4)
                .glass(.clear, in: Capsule())
            }

            if subManager.isSubscribed {
                // Demo: no App Store subscription exists, so there's nothing to manage.
                if !subManager.isDemoOnlyPro {
                    Button("Manage subscription") { showManage = true }
                        .buttonStyle(.bentoPrimary)
                }
            } else {
            Button {
                Task {
                    if subManager.products.isEmpty { await subManager.loadProducts() }
                    else { await subManager.subscribe(to: plan) }
                }
            } label: {
                ZStack {
                    if subManager.isWorking { ProgressView().tint(Mono.onWhite) }
                    else {
                        let price = subManager.priceLabel(for: plan)
                        Text(subManager.productsFailed ? "Try again" : price.isEmpty ? "Loading prices…" : "Subscribe · \(price)")
                    }
                }
            }
            .buttonStyle(.bentoPrimary)
            .disabled(subManager.isWorking || (!subManager.hasPrices && !subManager.productsFailed))
            .opacity(!subManager.hasPrices && !subManager.productsFailed ? 0.5 : 1)
            }

            if subManager.productsFailed && !subManager.isSubscribed {
                Text("Couldn't load prices from the App Store. Check your connection and try again.")
                    .font(.ui(size: 12)).foregroundColor(.ncEmber)
            }

            if let error = subManager.errorMessage {
                Text(error).font(.ui(size: 12)).foregroundColor(.ncEmber)
            }
            Text(subManager.isDemoOnlyPro
                 ? "Demo mode: Avalon Pro is switched on in the app for testing. No App Store subscription is active."
                 : subManager.isSubscribed
                 ? "Renews through your Apple Account. Change how you pay or cancel in Manage subscription."
                 : "Charged to your Apple Account when you confirm in Apple's payment sheet, with the payment method set up there. Renews automatically unless cancelled 24 hours before the period ends.")
                .font(.ui(size: 11)).foregroundColor(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
            if !subManager.isSubscribed {
                // App Review (3.1.2) wants the Terms and Privacy Policy linked from the purchase screen itself.
                LegalLinks().frame(maxWidth: .infinity)
            }
        }
        .padding(16)
        .glass(.tinted, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.ui(size: 18, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 52, height: 52)
                    .glass(.clear, in: Circle(), interactive: true)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")
            Spacer()
            if !subManager.isSubscribed {
                Button("Restore") { Task { await subManager.restorePurchases() } }
                    .font(.ui(size: 15, weight: .semibold)).foregroundColor(.white)
                    .padding(.horizontal, 20).frame(height: 52)
                    .glass(.clear, in: Capsule(), interactive: true)
                    .disabled(subManager.isWorking)
            }
        }
        .padding(.bottom, 4)
    }
}

#if DEBUG
#Preview("Payment") {
    NavigationStack { PaymentView() }
        .preferredColorScheme(.dark)
}
#endif
