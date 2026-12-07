import XCTest
@testable import NutriCore

/// The app's copy of the server's sharing rules: hidden characters stripped, avatars only from our own storage,
/// shared meals inside the server's limits. (The server enforces all of this itself; see
/// supabase/tests/hardening_sql_test.ts.)
final class SocialRulesTests: XCTestCase {
    private let base = URL(string: "https://ggxpqswpambvbnliopfv.supabase.co")!
    private let id = "0f8fad5b-d9cb-469f-a165-70867728950e"

    func testHiddenCharactersAreStripped() {
        XCTAssertEqual(SocialRules.plain("Al\u{200B}ice"), "Al ice")
        XCTAssertEqual(SocialRules.plain("\u{202E}ecilA"), "ecilA")
        XCTAssertEqual(SocialRules.plain("  Raw   milk\n\tkefir \u{FEFF}"), "Raw milk kefir")
        XCTAssertEqual(SocialRules.plain("Beef liver, raw (100 g) — 3.25%"), "Beef liver, raw (100 g) — 3.25%")
    }

    func testOnlyOurOwnAvatarsLoad() {
        let own = "https://ggxpqswpambvbnliopfv.supabase.co/storage/v1/object/public/avatars/\(id)/avatar.jpg"
        XCTAssertTrue(SocialRules.isOwnAvatar(URL(string: own)!, base: base))
        XCTAssertTrue(SocialRules.isOwnAvatar(URL(string: own + "?v=1765000000")!, base: base))
        for bad in [
            "https://tracker.example.com/pixel.jpg",
            "http://ggxpqswpambvbnliopfv.supabase.co/storage/v1/object/public/avatars/\(id)/avatar.jpg",
            "https://ggxpqswpambvbnliopfv.supabase.co.evil.com/storage/v1/object/public/avatars/\(id)/avatar.jpg",
            "https://user@ggxpqswpambvbnliopfv.supabase.co/storage/v1/object/public/avatars/\(id)/avatar.jpg",
            "https://ggxpqswpambvbnliopfv.supabase.co/storage/v1/object/public/other/\(id)/avatar.jpg",
            "https://ggxpqswpambvbnliopfv.supabase.co/storage/v1/object/public/avatars/\(id)/huge.png",
            "https://ggxpqswpambvbnliopfv.supabase.co/storage/v1/object/public/avatars/../\(id)/avatar.jpg",
            own + "?v=1&next=https://x.example",
        ] {
            XCTAssertFalse(SocialRules.isOwnAvatar(URL(string: bad)!, base: base), bad)
        }
    }

    private func entry(_ name: String, kcal: Double = 0) -> MealEntry {
        let m = MealEntry(); m.foodName = name; m.calories = kcal; return m
    }

    func testSharedMealsFitTheServerLimits() {
        var meal = SharedMeal(entry("Ribeye\u{200B} " + String(repeating: "x", count: 300), kcal: 1e9), userId: UUID())
        meal.protein = -5
        let shared = SocialRules.shareable(meal)
        XCTAssertEqual(shared.foodName.count, SocialRules.maxFoodName)
        XCTAssertFalse(shared.foodName.contains("\u{200B}"))
        XCTAssertEqual(shared.calories, 20_000)
        XCTAssertEqual(shared.protein, 0)
        XCTAssertEqual(SocialRules.shareable(SharedMeal(entry("\u{200B}"), userId: UUID())).foodName, "Food")
    }

    func testReportReasonsMatchTheServer() {
        XCTAssertEqual(ReportReason.allCases.map(\.rawValue), ["spam", "harassment", "inappropriate", "impersonation", "other"])
    }
}
