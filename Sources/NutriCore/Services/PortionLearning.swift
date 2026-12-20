import Foundation

/// Learns how one person's portions compare with the photo AI's estimates, from what they actually log.
///
/// Photo estimates are off in a consistent direction for a given person (their plates, their portions): on weighed
/// test plates the AI overestimated most of them, while studies of real meals find photo apps underestimating. So
/// rather than one fixed correction for everyone, each logged photo food records how its logged weight compares
/// with the AI's own estimate (an unchanged weight counts as agreement), and later photo scans start from estimates
/// scaled by the typical ratio.
///
/// Cautious by design: nothing changes before `minimumSamples` foods; the learned ratio is pulled towards 1 until
/// there are many; it never moves an estimate by more than a third; foods counted in pieces (3 eggs) and inferred
/// extras (cooking oil) are neither scaled nor learned from. Stored on the device only.
///
/// Foods logged as weighed on a scale are the truth rather than an eyeballed edit: they count `weighedWeight` times
/// as much, and are kept (`Weighed`) to show how far off the AI was for this person, alone and after adjusting.
enum PortionLearning {
    static let storageKey = "portionLearning.v1"
    static let minimumSamples = 6
    static let keptSamples = 40
    static let range: ClosedRange<Double> = 0.75...1.33
    static let weighedKey = "portionLearning.weighed.v1"
    static let weighedWeight = 3.0
    static let keptWeighed = 200

    /// A food weighed on a scale: the AI's own estimate, what the app showed (after this and `MealMemory`), the truth.
    struct Weighed: Codable, Equatable {
        var name: String
        var estimate: Double
        var shown: Double
        var weighed: Double
        var date: Date
    }

    /// Whether a food's weight is an estimate this learns from and adjusts.
    static func applies(to item: PhotoMeal.Item) -> Bool {
        !item.isInferred && (item.count ?? 0) <= 0 && item.grams > 0
    }

    /// The scale for the next photo's estimates (1 until there's enough to go on).
    static func factor(_ defaults: UserDefaults = .standard) -> Double {
        factor(samples: samples(defaults), weighed: weighedSamples(defaults))
    }

    /// From log ratios (logged / estimated); weighed ones count `weighedWeight` times as much.
    static func factor(samples: [Double], weighed: [Double] = []) -> Double {
        let points = samples.map { ($0, 1.0) } + weighed.map { ($0, weighedWeight) }
        let evidence = points.reduce(0) { $0 + $1.1 }
        guard evidence >= Double(minimumSamples) else { return 1 }
        let median = weightedMedian(points)
        // Shrunk towards no change: 20 foods count for two thirds of the evidence, 40 for four fifths.
        let weight = evidence / (evidence + 10)
        return min(max(exp(median * weight), range.lowerBound), range.upperBound)
    }

    /// The AI's foods with the learned scale applied (macros scale with the weight).
    static func adjust(_ items: [PhotoMeal.Item], by factor: Double) -> [PhotoMeal.Item] {
        guard factor != 1 else { return items }
        return items.map { applies(to: $0) ? $0.resized(to: ($0.grams * factor).rounded()) : $0 }
    }

    /// Records what was logged against what the AI estimated (before any adjustment: `estimatedGrams`, else
    /// `item.grams / factorUsed`).
    static func record(_ logged: [(item: PhotoMeal.Item, grams: Double)], factorUsed: Double, weighed: Bool = false,
                       now: Date = .now, _ defaults: UserDefaults = .standard) {
        if weighed {
            var kept = self.weighed(defaults)
            for (item, grams) in logged where applies(to: item) && grams > 0 {
                kept.append(Weighed(name: item.name, estimate: item.estimatedGrams ?? item.grams / factorUsed,
                                    shown: item.grams, weighed: grams, date: now))
            }
            if let data = try? JSONEncoder().encode(Array(kept.suffix(keptWeighed))) { defaults.set(data, forKey: weighedKey) }
            return
        }
        var all = samples(defaults)
        for (item, grams) in logged where applies(to: item) && grams > 0 {
            let estimate = item.estimatedGrams ?? item.grams / factorUsed
            // A food someone sets to a tenth or ten times the estimate is a different portion (half eaten, seconds),
            // not a correction of the estimate.
            let ratio = grams / estimate
            guard (0.25...4).contains(ratio) else { continue }
            all.append(log(ratio))
        }
        defaults.set(Array(all.suffix(keptSamples)), forKey: storageKey)
    }

    private static func weightedMedian(_ points: [(Double, Double)]) -> Double {
        let sorted = points.sorted { $0.0 < $1.0 }
        let half = sorted.reduce(0) { $0 + $1.1 } / 2
        var total = 0.0
        for (i, p) in sorted.enumerated() {
            total += p.1
            if total > half { return p.0 }
            // Exactly half: between this and the next, as an ordinary median of an even count.
            if total == half { return i + 1 < sorted.count ? (p.0 + sorted[i + 1].0) / 2 : p.0 }
        }
        return 0
    }

    static func weighed(_ defaults: UserDefaults = .standard) -> [Weighed] {
        guard let data = defaults.data(forKey: weighedKey) else { return [] }
        return (try? JSONDecoder().decode([Weighed].self, from: data)) ?? []
    }

    /// The weighed foods as log ratios against the AI's estimate (outliers left out, as for edits).
    static func weighedSamples(_ defaults: UserDefaults = .standard) -> [Double] {
        weighed(defaults).suffix(keptSamples).map { $0.weighed / $0.estimate }
            .filter { (0.25...4).contains($0) }.map { Foundation.log($0) }
    }

    /// How far off photo weights were against the scale: the AI alone and what the app showed, as the median
    /// error (0.2 = 20%); nil before any weighed foods.
    struct Accuracy: Equatable { var foods: Int; var ai: Double; var app: Double }

    static func accuracy(_ defaults: UserDefaults = .standard) -> Accuracy? {
        let all = weighed(defaults).filter { $0.estimate > 0 && $0.weighed > 0 }
        guard !all.isEmpty else { return nil }
        func median(_ v: [Double]) -> Double {
            let s = v.sorted()
            return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
        }
        return Accuracy(foods: all.count, ai: median(all.map { abs($0.estimate - $0.weighed) / $0.weighed }),
                        app: median(all.map { abs($0.shown - $0.weighed) / $0.weighed }))
    }

    static func samples(_ defaults: UserDefaults = .standard) -> [Double] {
        (defaults.array(forKey: storageKey) as? [Double]) ?? []
    }

    static func reset(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: storageKey)
        defaults.removeObject(forKey: weighedKey)
    }
}
