import SwiftData
import SwiftUI
import XCTest
@testable import NutriCore

@MainActor
final class WatchTests: XCTestCase {
    func testTapsAreLoggedOnceOnTheirOwnDay() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "WatchTests")); defaults.removePersistentDomain(forName: "WatchTests")
        let container = VitalisPreviewData.container, context = ModelContext(container)
        let yesterday = Date.now.addingTimeInterval(-86_400)
        let action = WatchAction(.water(ml: 250), at: yesterday)
        func ounces() throws -> Double { try context.fetch(FetchDescriptor<DailyHydration>()).filter { Calendar.current.isDate($0.date, inSameDayAs: yesterday) }.reduce(0) { $0 + $1.waterOunces } }
        let before = try ounces()
        XCTAssertTrue(WatchBridge.apply(try XCTUnwrap(WatchAction(message: action.message)), in: context, defaults: defaults))
        XCTAssertFalse(WatchBridge.apply(action, in: context, defaults: defaults), "a second delivery of one tap")
        XCTAssertEqual(try ounces() - before, 250 / WaterSheet.mlPerOunce, accuracy: 0.01)

        let usda = try XCTUnwrap(LocalUSDA.shared?.food(fdcId: 174899))
        context.insert(MealEntry(from: usda, servingSize: 98))
        let meals = try context.fetch(FetchDescriptor<MealEntry>()), food = try XCTUnwrap(WatchBridge.foods(from: meals).first)
        XCTAssertTrue(WatchBridge.apply(WatchAction(.food(food.id)), in: context, defaults: defaults))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<MealEntry>()), meals.count + 1)
        XCTAssertFalse(WatchBridge.apply(WatchAction(.food(UUID())), in: context, defaults: defaults))
        XCTAssertFalse(WatchBridge.apply(WatchAction(.water(ml: 90_000)), in: context, defaults: defaults))
    }

    func testStateSurvivesTheTripAndDraws() throws {
        let foods = [WatchFood(id: UUID(), name: "Eggs", amount: "2 eggs", kcal: 155), WatchFood(id: UUID(), name: "Greek yogurt with honey and blueberries", amount: "250 g", kcal: 240)]
        let state = WatchState(today: .placeholder, foods: foods)
        XCTAssertEqual(WatchState(message: state.message)?.foods, foods)
        let screens = HStack(alignment: .top, spacing: 12) {
            WatchHome(state: state) { _, _ in }.frame(width: 176).padding(8)
            WatchHome(state: state, added: "Added 250 ml") { _, _ in }.frame(width: 144).padding(8)
            WatchHome(state: WatchState(today: .empty, foods: [])) { _, _ in }.frame(width: 176, height: 200).padding(8)
        }.background(Color.black)
        let r = ImageRenderer(content: screens); r.scale = 2
        let a = XCTAttachment(image: try XCTUnwrap(r.uiImage)); a.name = "tour-watch"; a.lifetime = .keepAlways; add(a)
    }
}
