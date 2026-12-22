import XCTest
@testable import NutriCore

final class GlassMathTests: XCTestCase {
    func testEveryQuarterLitreIsOneGlass() {
        XCTAssertEqual((0..<6).map { GlassMath.share(of: 1500, glass: $0) }, [1, 1, 1, 1, 1, 1])
        XCTAssertEqual((0..<6).map { GlassMath.share(of: 250, glass: $0) }, [1, 0, 0, 0, 0, 0])
        XCTAssertEqual((0..<6).map { GlassMath.share(of: 625, glass: $0) }, [1, 1, 0.5, 0, 0, 0])
        for ml in stride(from: 50.0, through: 1500, by: 50) {
            let poured = (0..<6).map { GlassMath.share(of: ml, glass: $0) }.reduce(0, +) * GlassMath.millilitres
            XCTAssertEqual(poured, ml, accuracy: 0.001)
        }
    }

    /// The drawn height really holds that share of a tapered glass.
    func testHeightMatchesVolume() {
        XCTAssertEqual(GlassMath.height(volume: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(GlassMath.height(volume: 1), 1, accuracy: 1e-9)
        for v in stride(from: 0.1, through: 0.9, by: 0.1) {
            let h = GlassMath.height(volume: v), r = GlassMath.baseToRim
            func volume(_ height: Double) -> Double {   // summed in thin slices
                var sum = 0.0
                for slice in 0..<4000 {
                    let at: Double = height * (Double(slice) + 0.5) / 4000
                    let radius: Double = r + (1 - r) * at
                    sum += radius * radius * height / 4000
                }
                return sum
            }
            XCTAssertEqual(volume(h) / volume(1), v, accuracy: 1e-4)
        }
        XCTAssertGreaterThan(GlassMath.height(volume: 0.5), 0.5)
    }

    func testAnswerWordsKeepTheText() {
        let text = "Most iron per serving\n\nRibeye  2.6 mg\nBeef liver 6 mg."
        XCTAssertEqual(AnswerText.words(in: text).joined(), text)
        XCTAssertLessThan(WordReveal.length(300), 1.6)
        XCTAssertLessThan(WordReveal.length(12), 0.8)
    }
}
