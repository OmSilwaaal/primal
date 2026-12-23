import XCTest
@testable import NutriCore

final class SunMathTests: XCTestCase {
    func testEveryFiveMinutesIsOneRay() {
        for minutes in stride(from: 5.0, through: 120, by: 5) {
            let lit = (0..<SunMath.rays).map { SunMath.share(of: minutes, ray: $0) }
            XCTAssertEqual(lit.reduce(0, +) * SunMath.minutesPerRay, minutes, accuracy: 0.001)
            XCTAssertEqual(lit.filter { $0 == 1 }.count, Int(minutes / 5))
        }
        XCTAssertEqual(SunMath.share(of: 7.5, ray: 1), 0.5, accuracy: 1e-9)
    }

    func testGoalShare() {
        XCTAssertEqual(SunMath.percent(15, goal: 30), 50)
        XCTAssertEqual(SunMath.percent(45, goal: 30), 150)
        XCTAssertEqual(SunMath.percent(10, goal: 0), 1000)   // never divides by zero
    }
}
