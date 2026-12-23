import SwiftUI
import SwiftData
import Supabase

@main
struct NutriCoreApp: App {
    @StateObject private var store = LocalStore.shared

    init() {
        #if DEBUG
        HitchMonitor.startIfRequested()
        #endif
        // SwiftData keeps its store in Application Support (inside the App Group, shared with the widgets). On a
        // fresh install that folder doesn't exist yet, and Core Data logs a page of errors before recovering, so
        // make it first.
        let fm = FileManager.default
        let folders = [fm.containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshot.appGroup)?
                           .appendingPathComponent("Library/Application Support"),
                       fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first]
        for case let folder? in folders { try? fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        WatchBridge.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            // UI tests and screenshots: straight to the tabs on the sample store (`-uiTestTabs`, optionally
            // `-uiTestTab data`). Compiled out of release builds.
            if UITestLaunch.freshStart {
                root
            } else if let tab = UITestLaunch.tab {
                ZStack {
                    ContentView(initialTab: tab)
                    // With the brief, the launch animation too, as a real launch has it (`-showBrief`).
                    if UITestLaunch.showsBrief { LaunchHandoff() }
                }
                .modelContainer(UITestLaunch.demoWeek ? AvalonDemoWeek.container : VitalisPreviewData.container)
                .preferredColorScheme(.dark)
            } else {
                root
            }
            #else
            root
            #endif
        }
    }

    private var root: some View {
        RootView()
            // Each account has its own database: a different one rebuilds every screen on it.
            .id(store.file)
            .modelContainer(store.container)
            .preferredColorScheme(.dark)
            .onOpenURL { url in
                if url.host == WidgetSnapshot.addFoodURL.host { AppLink.shared.wantsAddFood = true; return }
                Task { await AuthManager.shared.handle(url: url) }
            }
            .modifier(PasswordResetPresenter())
    }
}

/// Asked for from outside the app (the widget's button); ContentView opens it once it's on screen.
@MainActor final class AppLink: ObservableObject {
    static let shared = AppLink()
    @Published var wantsAddFood = false
}

#if DEBUG
enum UITestLaunch {
    /// `-uiTestFresh`: forget sign-in, onboarding, consent and the guest paywall, so the first-run path shows.
    static let freshStart: Bool = {
        guard ProcessInfo.processInfo.arguments.contains("-uiTestFresh") else { return false }
        // Written as explicit "off" values (not removed), so nothing in another defaults domain can show through.
        let defaults = UserDefaults.standard
        for key in ["isGuest", "hasCompletedOnboarding", "guestDismissedPaywall", AppTour.seenKey] { defaults.set(false, forKey: key) }
        defaults.set(0, forKey: "legalAcceptedVersion")
        defaults.removeObject(forKey: "legalAcceptedAt")
        return true
    }()

    /// `-demoWeek`: three weeks of varied sample meals instead of the preview store (see `AvalonDemoWeek`).
    static var demoWeek: Bool { ProcessInfo.processInfo.arguments.contains("-demoWeek") }
    static var showsBrief: Bool { ProcessInfo.processInfo.arguments.contains("-showBrief") }

    static var tab: AppTab? {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-uiTestTabs") else { return nil }
        if let i = args.firstIndex(of: "-uiTestTab"), i + 1 < args.count {
            return ["home": .home, "map": .map, "scan": .scan, "data": .data, "profile": .profile][args[i + 1]] ?? .home
        }
        return .home
    }
}
#endif

// MARK: - Root routing view
struct RootView: View {
    @StateObject private var authManager = AuthManager.shared
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @AppStorage("accountDismissedPaywall") private var accountDismissedPaywall = false
    @AppStorage(AuthManager.guestDismissedPaywallKey) private var guestDismissedPaywall = false
    @StateObject private var subManager = SubscriptionManager.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var legalAccepted = LegalAcceptance.isCurrent
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.system.rawValue

    // ── DEV BYPASS ──────────────────────────────────────────────────────────
    // Set this to `true` to skip login & onboarding during development.
    // Set back to `false` before shipping.
    private let DEV_BYPASS_AUTH = false
    // ────────────────────────────────────────────────────────────────────────

    var body: some View {
        ZStack {
            content
            LaunchHandoff()
        }
            // The language chosen in Settings, for everything (Arabic also lays out right to left).
            .appLanguage(AppLanguage(rawValue: languageCode) ?? .system)
            // A subscription can lapse, renew or be bought elsewhere while the app is in the background.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await subManager.refreshEntitlement() } }
            }
            .task(id: authManager.isAuthenticated) {
                // The subscription belongs to the Apple ID, so check it whether or not anyone is signed in.
                await subManager.refreshEntitlement()
                if authManager.isAuthenticated {
                    await SocialService.shared.bootstrap()
                } else {
                    SocialService.shared.reset()
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        #if DEBUG
        // Screenshots: `-uiTestLogin` shows the sign-in screen whatever the account state (`-uiTestLoginEmail`
        // opens its email form).
        if ProcessInfo.processInfo.arguments.contains("-uiTestLogin") { OnboardingView() } else { realContent }
        #else
        realContent
        #endif
    }

    @ViewBuilder
    private var realContent: some View {
        if DEV_BYPASS_AUTH {
            ContentView()
        } else if (authManager.isAuthenticated || authManager.isGuest) && !legalAccepted {
            // Nothing past the login screen is usable until the current policies are accepted.
            LegalConsentView { withAnimation(Motion.page) { legalAccepted = true } }
        } else if authManager.isGuest {
            // Guests skip profile setup (it stays available from the Profile tab). They see the paywall once,
            // since an App Store subscription doesn't need an account, and can dismiss it with "Not now".
            if subManager.isSubscribed || guestDismissedPaywall {
                ContentView()
            } else {
                PaywallView(onNotNow: { guestDismissedPaywall = true })
            }
        } else if authManager.isAuthenticated {
            if hasCompletedOnboarding {
                if subManager.isSubscribed || accountDismissedPaywall {
                    ContentView()
                } else {
                    // Free accounts see the plans once, as guests do, and carry on with everything that's free.
                    PaywallView(onNotNow: { accountDismissedPaywall = true })
                }
            } else {
                ProfileSetupView()
            }
        } else {
            OnboardingView()
        }
    }
}
