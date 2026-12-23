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

    func testSharedMealsAreNamesAndTimesOnly() throws {
        let shared = SocialRules.shareable(SharedMeal(entry("Ribeye\u{200B} " + String(repeating: "x", count: 300), kcal: 900), userId: UUID()))
        XCTAssertEqual(shared.foodName.count, SocialRules.maxFoodName)
        XCTAssertFalse(shared.foodName.contains("\u{200B}"))
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(shared)) as? [String: Any])
        XCTAssertEqual(Set(sent.keys), ["id", "user_id", "food_name", "eaten_at"], "no calories, macros or amounts leave the phone")
        XCTAssertEqual(SocialRules.shareable(SharedMeal(entry("\u{200B}"), userId: UUID())).foodName, "Food")
    }

    func testSharedGoalsAreThisWeeksMetOnesUnlessHidden() throws {
        let cal = Calendar.current, today = cal.startOfDay(for: .now)
        let old = cal.date(byAdding: .day, value: -20, to: today)!
        let walk = Goal(title: "Walk", icon: "figure.walk", start: old), secret = Goal(title: "Secret", icon: "heart", start: old)
        secret.hiddenFromFriends = true
        for g in [walk, secret] { g.toggle(on: today); g.toggle(on: cal.date(byAdding: .day, value: -10, to: today)!) }
        let met = SharedGoal.met([walk, secret], log: GoalLog(meals: []), userId: UUID())
        XCTAssertEqual(met.map(\.title), ["Walk"])
        XCTAssertEqual(met.first?.day, SharedGoal.dayFormat.string(from: today))
        XCTAssertEqual(walk.goalKeysSent(met), ["user_id", "goal_id", "day", "title", "icon"], "never the amount")
    }

    func testAProfileFromAnOlderServerStillReadsAndSendsNoNewColumn() throws {
        let row = #"{"user_id":"0f8fad5b-d9cb-469f-a165-70867728950e","username":"om","display_name":"Om","bio":"","avatar_url":null,"is_private":true,"meal_visibility":"nobody"}"#
        let profile = try JSONDecoder().decode(PublicProfile.self, from: Data(row.utf8))
        XCTAssertFalse(profile.sharesGoals); XCTAssertFalse(profile.sharesMeals)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(profile), as: UTF8.self).contains("goal_visibility"))
    }

    func testAFriendsDayInAFewWords() {
        XCTAssertNil(FriendDay().foodsText)
        XCTAssertEqual(FriendDay(foods: ["Chicken breast, roasted", "Rice", "Kale", "Tea"]).foodsText, "Chicken breast, Rice +2")
        XCTAssertEqual(FriendDay(goals: ["Walk"]).goalsText, "Walk")
        XCTAssertEqual(FriendDay(goals: ["Walk", "Sun"]).goalsText, "2 goals done")
    }

    func testReportReasonsMatchTheServer() {
        XCTAssertEqual(ReportReason.allCases.map(\.rawValue), ["spam", "harassment", "inappropriate", "impersonation", "other"])
    }
}

private extension Goal {
    func goalKeysSent(_ goals: [SharedGoal]) -> Set<String> {
        let data = try! JSONEncoder().encode(goals[0])
        return Set((try! JSONSerialization.jsonObject(with: data) as! [String: Any]).keys)
    }
}
