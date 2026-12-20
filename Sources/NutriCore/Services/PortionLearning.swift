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
enum PortionLearning {
    static let storageKey = "portionLearning.v1"
    static let minimumSamples = 6
    static let keptSamples = 40
    static let range: ClosedRange<Double> = 0.75...1.33

    /// Whether a food's weight is an estimate this learns from and adjusts.
    static func applies(to item: PhotoMeal.Item) -> Bool {
        !item.isInferred && (item.count ?? 0) <= 0 && item.grams > 0
    }

    /// The scale for the next photo's estimates (1 until there's enough to go on).
    static func factor(_ defaults: UserDefaults = .standard) -> Double {
        factor(samples: samples(defaults))
    }

    static func factor(samples: [Double]) -> Double {
        guard samples.count >= minimumSamples else { return 1 }
        let sorted = samples.sorted()
        let median = sorted.count % 2 == 1 ? sorted[sorted.count / 2]
            : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
        // Shrunk towards no change: 20 foods count for two thirds of the evidence, 40 for four fifths.
        let weight = Double(samples.count) / Double(samples.count + 10)
        return min(max(exp(median * weight), range.lowerBound), range.upperBound)
    }

    /// The AI's foods with the learned scale applied (macros scale with the weight).
    static func adjust(_ items: [PhotoMeal.Item], by factor: Double) -> [PhotoMeal.Item] {
        guard factor != 1 else { return items }
        return items.map { item in
            guard applies(to: item) else { return item }
            var scaled = item
            scaled.grams = (item.grams * factor).rounded()
            let k = scaled.grams / item.grams
            scaled.kcal *= k; scaled.protein *= k; scaled.carbs *= k; scaled.fat *= k
            return scaled
        }
    }

    /// Records what was logged against what the AI estimated (before any scaling: `item.grams / factorUsed`).
    static func record(_ logged: [(item: PhotoMeal.Item, grams: Double)], factorUsed: Double,
                       _ defaults: UserDefaults = .standard) {
        var all = samples(defaults)
        for (item, grams) in logged where applies(to: item) && grams > 0 {
            let estimate = item.grams / factorUsed
            // A food someone sets to a tenth or ten times the estimate is a different portion (half eaten, seconds),
            // not a correction of the estimate.
            let ratio = grams / estimate
            guard (0.25...4).contains(ratio) else { continue }
            all.append(log(ratio))
        }
        defaults.set(Array(all.suffix(keptSamples)), forKey: storageKey)
    }

    static func samples(_ defaults: UserDefaults = .standard) -> [Double] {
        (defaults.array(forKey: storageKey) as? [Double]) ?? []
    }

    static func reset(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: storageKey)
    }
}
