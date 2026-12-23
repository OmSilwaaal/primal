import Foundation
import StoreKit
import Supabase

/// Vitalis Pro, sold as an auto-renewing App Store subscription (StoreKit 2).
///
/// The source of truth is `Transaction.currentEntitlements`: transactions are signed by the App Store and
/// verified by StoreKit on device, so the app can't be tricked into granting itself access. The subscription
/// belongs to the Apple ID, not the Vitalis account; purchases made while signed in carry the account's
/// user ID as `appAccountToken` so they can be matched server-side later.
@MainActor
final class SubscriptionManager: ObservableObject {
    static let shared = SubscriptionManager()

    enum Plan: String, CaseIterable, Identifiable {
        case monthly, annual
        var id: String { rawValue }

        /// Must match the product IDs in App Store Connect and Vitalis.storekit.
        var productID: String { "com.omsilwal.NutriCorePrimal.pro.\(rawValue)" }
        var title: String { self == .monthly ? "Monthly" : "Annual" }
    }

    @Published private(set) var isSubscribed: Bool
    /// When the current subscription period ends (it renews then unless cancelled); nil without one.
    @Published private(set) var expirationDate: Date?
    @Published private(set) var isWorking = false
    @Published private(set) var products: [Plan: Product] = [:]
    @Published var errorMessage: String?
    /// The App Store didn't give us the plans (offline, or not available): the paywall offers to try again.
    @Published private(set) var productsFailed = false
    /// Apple's signed renewal record, only while a failed renewal is in its billing grace period.
    private(set) var graceRenewalJWS: String?

    private static let cacheKey = "isSubscribed"
    private var updatesTask: Task<Void, Never>?

    /// DEMO ONLY: the app treats this device as Avalon Pro at all times, so Ask on Home can be tried without buying.
    /// The server still checks Apple's record, so Ask only answers while `AI_ASK_FREE_PER_DAY` is raised on the
    /// server (see supabase/functions/_shared/ai_rules.ts). Off under tests so they see the real state.
    /// Set false (or delete) before release, together with `CameraView.demoUnlimitedScans`.
    static let demoAlwaysPro: Bool = {
        let process = ProcessInfo.processInfo
        let underTest = process.environment["XCTestConfigurationFilePath"] != nil
            || process.arguments.contains { $0.hasPrefix("-uiTest") }
        return !underTest
    }()

    /// Pro only because of `demoAlwaysPro`: no App Store subscription behind it, so nothing renews or can be managed.
    /// Reads the cache, which always holds the real answer (see setSubscribed).
    var isDemoOnlyPro: Bool { Self.demoAlwaysPro && !UserDefaults.standard.bool(forKey: Self.cacheKey) }

    private init() {
        // Cached so the app opens correctly offline; refreshEntitlement() corrects it.
        isSubscribed = Self.demoAlwaysPro || UserDefaults.standard.bool(forKey: Self.cacheKey)
        // Renewals, refunds, Ask to Buy approvals and purchases made on other devices arrive here.
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let transaction) = update { await transaction.finish() }
                await self?.refreshEntitlement()
            }
        }
        Task { await loadProducts() }
    }

    private func setSubscribed(_ value: Bool) {
        isSubscribed = value || Self.demoAlwaysPro
        // The cache keeps the real answer, so turning the demo off restores the true state.
        UserDefaults.standard.set(value, forKey: Self.cacheKey)
    }

    // MARK: - Products

    func loadProducts() async {
        productsFailed = false
        #if DEBUG
        if Self.showsSamplePrices { return }
        #endif
        // The App Store sometimes never answers: after a while say so, and offer to try again.
        let timeout = Task {
            try await Task.sleep(for: .seconds(12))
            productsFailed = products.isEmpty
        }
        defer { timeout.cancel() }
        do {
            let loaded = try await Product.products(for: Plan.allCases.map(\.productID))
            var byPlan: [Plan: Product] = [:]
            for plan in Plan.allCases { byPlan[plan] = loaded.first { $0.id == plan.productID } }
            products = byPlan
            productsFailed = byPlan.isEmpty
        } catch {
            productsFailed = products.isEmpty
            print("Loading products failed: \(error)")
        }
    }

    #if DEBUG
    /// `-demoPrices`: the prices in Vitalis.storekit, for screenshots where the App Store can't be reached.
    static let showsSamplePrices = ProcessInfo.processInfo.arguments.contains("-demoPrices")
    #endif

    /// There's a price to show and subscribe at.
    var hasPrices: Bool { !priceLabel(for: .annual).isEmpty || !priceLabel(for: .monthly).isEmpty }

    /// Localized price from the App Store, e.g. "$9.99 / month". Empty until products load.
    func priceLabel(for plan: Plan) -> String {
        #if DEBUG
        if Self.showsSamplePrices { return plan == .monthly ? "$9.99 / month" : "$71.99 / year" }
        #endif
        guard let product = products[plan] else { return "" }
        return "\(product.displayPrice) / \(plan == .monthly ? "month" : "year")"
    }

    /// Second line under each plan; the annual one shows its monthly equivalent.
    func detail(for plan: Plan) -> String {
        #if DEBUG
        if Self.showsSamplePrices, plan == .annual { return "Best value · $6.00/month equivalent" }
        #endif
        guard plan == .annual, let product = products[plan] else { return "Cancel anytime" }
        let monthly = (product.price / 12).formatted(product.priceFormatStyle)
        return "Best value · \(monthly)/month equivalent"
    }

    /// Annual saving against twelve monthly payments, e.g. 40.
    var annualSavingsPercent: Int? {
        #if DEBUG
        if Self.showsSamplePrices { return 40 }
        #endif
        guard let m = products[.monthly]?.price, let a = products[.annual]?.price, m > 0 else { return nil }
        let saving = (1 - (a as NSDecimalNumber).doubleValue / ((m as NSDecimalNumber).doubleValue * 12)) * 100
        return saving >= 1 ? Int(saving.rounded()) : nil
    }

    // MARK: - Entitlement

    /// Recomputes access from the App Store's current entitlements.
    @discardableResult
    func refreshEntitlement() async -> Bool {
        let ids = Set(Plan.allCases.map(\.productID))
        var entitled = false
        var latest: Date?
        var renewal: String?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  ids.contains(transaction.productID),
                  transaction.revocationDate == nil else { continue }
            var end = transaction.expirationDate
            if let expired = end, expired <= Date() {
                // Past its date: only a billing grace period (Apple retrying the card) keeps Pro on.
                guard let grace = await Self.gracePeriod(of: transaction) else { continue }
                end = grace.until
                renewal = grace.jws
            }
            entitled = true
            if let end { latest = max(latest ?? end, end) }
        }
        graceRenewalJWS = renewal
        expirationDate = latest
        setSubscribed(entitled)
        return entitled
    }

    /// The grace period a lapsed subscription is in, if it's in one.
    private static func gracePeriod(of transaction: Transaction) async -> (until: Date, jws: String)? {
        guard let status = await transaction.subscriptionStatus, status.state == .inGracePeriod,
              case .verified(let info) = status.renewalInfo, let until = info.gracePeriodExpirationDate, until > Date()
        else { return nil }
        return (until, status.renewalInfo.jwsRepresentation)
    }

    /// The App Store's signed record of the current Pro subscription (JWS), for the server to verify with Apple —
    /// the server never takes the app's word that someone is Pro. Nil without one.
    func entitlementJWS() async -> String? {
        let ids = Set(Plan.allCases.map(\.productID))
        var latest: (jws: String, expires: Date)?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, ids.contains(transaction.productID),
                  transaction.revocationDate == nil else { continue }
            let expires = transaction.expirationDate ?? .distantFuture
            if expires <= Date(), await Self.gracePeriod(of: transaction) == nil { continue }
            if latest == nil || expires > latest!.expires { latest = (result.jwsRepresentation, expires) }
        }
        return latest?.jws
    }

    /// The subscription is tied to the Apple ID, so this only resets the cache; the next refresh restores it.
    func clearOnSignOut() { setSubscribed(false) }

    // MARK: - Purchase

    func subscribe(to plan: Plan) async {
        guard !isWorking else { return }
        errorMessage = nil
        guard let product = products[plan] else {
            await loadProducts()
            if products[plan] == nil { errorMessage = "Couldn't reach the App Store. Check your connection and try again." }
            return
        }
        isWorking = true
        defer { isWorking = false }

        var options: Set<Product.PurchaseOption> = []
        if let userId = supabase.auth.currentUser?.id { options.insert(.appAccountToken(userId)) }

        do {
            switch try await product.purchase(options: options) {
            case .success(.verified(let transaction)):
                await transaction.finish()
                await refreshEntitlement()
            case .success(.unverified(_, let error)):
                errorMessage = "The App Store couldn't verify this purchase. (\(error.localizedDescription))"
            case .pending:
                errorMessage = "Your purchase is waiting for approval. You'll get access as soon as it's approved."
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Asks the App Store to sync this Apple ID's purchases. Shows a sign-in prompt if needed.
    func restorePurchases() async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await AppStore.sync()
        } catch StoreKitError.userCancelled {
            return
        } catch {
            // Still worth checking what this phone already knows.
            if !(await refreshEntitlement()) {
                errorMessage = "Couldn't reach the App Store. Check your connection and try again."
            }
            return
        }
        if !(await refreshEntitlement()) {
            errorMessage = "No active Avalon Pro subscription found for this Apple ID."
        }
    }

    #if DEBUG
    /// Development only: unlocks the app locally without a purchase. Compiled out of release builds.
    func debugUnlock() { setSubscribed(true) }
    #endif
}
