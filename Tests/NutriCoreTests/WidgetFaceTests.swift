import SwiftUI
import XCTest
@testable import NutriCore

@MainActor
final class WidgetFaceTests: XCTestCase {
    func testOlderSnapshotsStillOpen() throws {
        let old = #"{"day":0,"calories":500,"calorieGoal":2000,"waterLitres":1,"waterGoalLitres":3.5,"sunMinutes":5,"sunGoalMinutes":30}"#
        let s = try JSONDecoder().decode(WidgetSnapshot.self, from: Data(old.utf8))
        XCTAssertNil(s.protein); XCTAssertEqual(TodayStat.protein.share(s), 0); XCTAssertEqual(TodayStat.calories.share(s), 0.25)
    }

    func testFacesDraw() throws {
        var over = WidgetSnapshot.placeholder; over.calories = 2350
        let faces: [(WidgetSnapshot, TodayStat, [TodayStat], TodayLook, Bool)] = [
            (.placeholder, .calories, [.protein, .water, .sun], .aurora, false), (.placeholder, .protein, [.calories, .burned, .fat], .ink, false),
            (over, .calories, [.water, .water, .carbs], .paper, false), (.empty, .calories, [.water], .aurora, false),
            (.placeholder, .calories, [.protein, .water, .sun], .aurora, true), (.placeholder, .water, [.calories, .burned, .carbs], .paper, true)]
        let sheet = VStack(spacing: 14) {
            ForEach(0..<faces.count, id: \.self) { i in
                let f = faces[i]
                TodayFace(snapshot: f.0, main: f.1, rows: f.2, look: f.3, wide: f.4, addURL: f.4 ? WidgetSnapshot.addFoodURL : nil)
                    .padding(16).frame(width: f.4 ? 338 : 158, height: 158).background(f.3.background).clipShape(RoundedRectangle(cornerRadius: 24))
            }
        }.padding(14).background(Color.gray)
        let r = ImageRenderer(content: sheet); r.scale = 2
        let a = XCTAttachment(image: try XCTUnwrap(r.uiImage)); a.name = "tour-widget"; a.lifetime = .keepAlways; add(a)
    }
}
