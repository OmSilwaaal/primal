import StoreKit
import StoreKitTest
import XCTest
@testable import NutriCore

/// Vitalis Pro against the local App Store (Vitalis.storekit): prices, buying, renewal dates, expiry, refunds,
/// Ask to Buy, failed and cancelled purchases, and restore. Everything goes through SubscriptionManager, as the app does.
@MainActor
final class SubscriptionTests: XCTestCase {
    private var session: SKTestSession!
    private let subs = SubscriptionManager.shared
    private var cachedBefore = false

    override func setUp() async throws {
        cachedBefore = UserDefaults.standard.bool(forKey: "isSubscribed")
        // The local App Store only answers when Xcode attaches it (⌘U in Xcode). From the command line it often
        // doesn't, and every call then waits forever, so check first with a time limit.
        let reachable = await withTaskGroup(of: Bool.self) { group in
            group.addTask { (try? await Product.products(for: [SubscriptionManager.Plan.monthly.productID]))?.isEmpty == false }
            group.addTask { try? await Task.sleep(for: .seconds(8)); return false }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        guard reachable else {
            throw XCTSkip("The local App Store (Vitalis.storekit) isn't attached to this run; run the tests from Xcode (⌘U).")
        }
        session = try SKTestSession(configurationFileNamed: "Vitalis")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.askToBuyEnabled = false
        await subs.loadProducts()
        await subs.refreshEntitlement()
        subs.errorMessage = nil
        XCTAssertFalse(subs.isSubscribed, "starts without Pro")
    }

    override func tearDown() async throws {
        guard let session else { return }
        session.clearTransactions()
        await subs.refreshEntitlement()
        subs.errorMessage = nil
        UserDefaults.standard.set(cachedBefore, forKey: "isSubscribed")
    }

    func testPricesLoadForBothPlans() {
        XCTAssertEqual(subs.priceLabel(for: .monthly), "$9.99 / month")
        XCTAssertEqual(subs.priceLabel(for: .annual), "$71.99 / year")
        XCTAssertEqual(subs.annualSavingsPercent, 40)
        XCTAssertTrue(subs.detail(for: .annual).contains("$6.00/month"), subs.detail(for: .annual))
    }

    func testBuyingMonthlyUnlocksProUntilNextMonth() async throws {
        await subs.subscribe(to: .monthly)
        XCTAssertNil(subs.errorMessage)
        XCTAssertTrue(subs.isSubscribed)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "isSubscribed"), "cached for offline launches")
        let end = try XCTUnwrap(subs.expirationDate)
        let days = end.timeIntervalSinceNow / 86_400
        XCTAssertTrue((27...32).contains(days), "renews in about a month, got \(days) days")
        let jws = await subs.entitlementJWS()
        XCTAssertEqual(jws?.split(separator: ".").count, 3, "a signed record for the server to check")
    }

    func testBuyingAnnualRenewsInAYear() async throws {
        await subs.subscribe(to: .annual)
        XCTAssertTrue(subs.isSubscribed)
        let days = try XCTUnwrap(subs.expirationDate).timeIntervalSinceNow / 86_400
        XCTAssertTrue((360...367).contains(days), "got \(days) days")
    }

    func testExpiryTakesProAway() async throws {
        await subs.subscribe(to: .monthly)
        XCTAssertTrue(subs.isSubscribed)
        try session.expireSubscription(productIdentifier: SubscriptionManager.Plan.monthly.productID)
        await subs.refreshEntitlement()
        XCTAssertFalse(subs.isSubscribed)
        XCTAssertNil(subs.expirationDate)
        let jws = await subs.entitlementJWS()
        XCTAssertNil(jws, "nothing to show the server once it has expired")
    }

    func testRefundTakesProAway() async throws {
        await subs.subscribe(to: .monthly)
        let transaction = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: transaction.identifier)
        await subs.refreshEntitlement()
        XCTAssertFalse(subs.isSubscribed)
    }

    func testAskToBuyWaitsThenUnlocksWhenApproved() async throws {
        session.askToBuyEnabled = true
        await subs.subscribe(to: .monthly)
        XCTAssertFalse(subs.isSubscribed)
        XCTAssertEqual(subs.errorMessage?.contains("waiting for approval"), true)
        let pending = try XCTUnwrap(session.allTransactions().first)
        try session.approveAskToBuyTransaction(identifier: pending.identifier)
        // The approval arrives through Transaction.updates, which SubscriptionManager listens to.
        for _ in 0..<50 where !subs.isSubscribed { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(subs.isSubscribed, "approved Ask to Buy should unlock Pro without reopening the app")
    }

    func testAFailedPurchaseSaysSoAndUnlocksNothing() async throws {
        try await session.setSimulatedError(.purchase(.purchaseNotAllowed), forAPI: .purchase)
        await subs.subscribe(to: .monthly)
        XCTAssertFalse(subs.isSubscribed)
        XCTAssertNotNil(subs.errorMessage)
        XCTAssertFalse(subs.isWorking, "the button comes back")
        try await session.setSimulatedError(nil, forAPI: .purchase)
    }

    func testRestoreFindsAnEarlierPurchase() async throws {
        await subs.subscribe(to: .annual)
        subs.clearOnSignOut()   // as after signing out: the cache is cleared, the Apple ID still owns it
        XCTAssertFalse(subs.isSubscribed)
        await subs.restorePurchases()
        XCTAssertTrue(subs.isSubscribed)
        XCTAssertNil(subs.errorMessage)
    }

    func testRestoreWithNothingToRestoreSaysSo() async {
        await subs.restorePurchases()
        XCTAssertFalse(subs.isSubscribed)
        XCTAssertEqual(subs.errorMessage, "No active Vitalis Pro subscription found for this Apple ID.")
    }

    func testBuyingTwiceDoesNotDoubleCharge() async throws {
        await subs.subscribe(to: .monthly)
        await subs.subscribe(to: .monthly)
        let active = session.allTransactions().filter { $0.productIdentifier.hasSuffix("monthly") && $0.state == .purchased }
        XCTAssertEqual(active.count, 1, "the App Store shouldn't sell an active subscription again")
    }
}
