import XCTest
@testable import NutriCore

/// Ask's chat: nutrient questions are answered on the phone from the log; without Pro anything else says so
/// (no request is made); the conversation is kept and can be cleared.
@MainActor
final class AskChatTests: XCTestCase {
    private func meal(_ name: String, iron: Double, daysAgo: Int = 1) -> MealEntry {
        let m = MealEntry()
        m.foodName = name; m.iron = iron
        m.date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now)!
        return m
    }

    override func setUp() async throws { AskChat.shared.clear() }

    func testANutrientIsRankedFromTheLastThirtyDays() throws {
        let meals = [meal("Beef liver, raw", iron: 6.5), meal("Ribeye", iron: 2.6), meal("Oysters", iron: 9, daysAgo: 45)]
        let answer = try XCTUnwrap(NutrientRanking.answer("Which of my foods has the most iron?", meals: meals))
        guard case .ranking(let title, let rows) = answer.kind else { return XCTFail("not a ranking") }
        XCTAssertTrue(title.lowercased().contains("iron"))
        XCTAssertEqual(rows.map(\.food), ["Beef Liver", "Ribeye"], "best first, and nothing older than 30 days")
        XCTAssertNil(NutrientRanking.answer("Is raw liver safe to eat?", meals: meals))
    }

    func testWithoutProANutrientQuestionStillGetsAnAnswer() async {
        await AskChat.shared.send("What has the most iron?", meals: [meal("Beef liver", iron: 6.5)], isPro: false)
        XCTAssertEqual(AskChat.shared.messages.count, 2)
        XCTAssertEqual(AskChat.shared.messages.first?.kind, .question)
        if case .ranking = AskChat.shared.messages.last?.kind {} else { XCTFail("expected a ranking") }
    }

    func testWithoutProOtherQuestionsSayItsPro() async {
        await AskChat.shared.send("Is raw milk good for me?", meals: [], isPro: false)
        XCTAssertEqual(AskChat.shared.messages.last?.kind, .proRequired)
    }

    func testTooShortQuestionsAreIgnoredAndTheChatClears() async {
        await AskChat.shared.send("  hi ", meals: [], isPro: false)
        XCTAssertTrue(AskChat.shared.messages.isEmpty)
        await AskChat.shared.send("Is raw milk good for me?", meals: [], isPro: false)
        AskChat.shared.clear()
        XCTAssertTrue(AskChat.shared.messages.isEmpty)
    }

    func testConversationIsOffUntilTheServerAcceptsIt() {
        // The deployed `ai` function refuses unknown fields; this flips after its update is deployed.
        XCTAssertFalse(VitalisAI.sendsConversation)
    }
}
