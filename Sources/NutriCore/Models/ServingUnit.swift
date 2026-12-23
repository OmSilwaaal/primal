import Foundation

/// A way to measure a portion: grams, ounces, or one of the food's own units ("medium" banana = 118 g, an egg yolk,
/// "cup, sliced"). Grams stay the source of truth everywhere; a unit only changes how the amount is shown and stepped.
struct ServingUnit: Hashable, Codable, Identifiable, Sendable {
    var name: String
    var plural: String
    /// Grams in one unit.
    var grams: Double

    var id: String { name }

    static let gram = ServingUnit(name: "g", plural: "g", grams: 1)
    static let ounce = ServingUnit(name: "oz", plural: "oz", grams: 28.349523125)
    static let pound = ServingUnit(name: "lb", plural: "lb", grams: 453.59237)

    var isGram: Bool { name == Self.gram.name }
    var isOunce: Bool { name == Self.ounce.name }
    var isPound: Bool { name == Self.pound.name }
    var isWeight: Bool { isGram || isOunce || isPound }

    /// Volumes and spoons step in halves; pieces (a banana, a large egg, a slice) step in wholes.
    var isMeasure: Bool {
        // The first word only, whole ("cup, sliced", "fl oz", "tbsp"): "cupcake" or "flatbread" are pieces.
        let head = name.lowercased().split(whereSeparator: { !$0.isLetter }).first.map(String.init) ?? ""
        return ["cup", "cups", "tbsp", "tsp", "tablespoon", "teaspoon", "fl", "pint", "quart", "liter", "litre", "ml",
                "stick"].contains(head)
    }

    /// How many of this unit `grams` is.
    func quantity(ofGrams g: Double) -> Double { grams > 0 ? g / grams : 0 }

    // MARK: Stepping

    static let maxGrams = 3000.0

    /// The amount one tap up or down moves to, snapped to the unit's grid: 25 g (5 g under 25), ½ oz under 2 oz then
    /// 1 oz, quarters of a piece under one, then whole pieces (halves for cups and spoons).
    func stepped(_ g: Double, up: Bool) -> Double {
        if isGram {
            let step: Double = up ? (g < 25 ? 5 : 25) : (g <= 25 ? 5 : 25)
            return min(Self.maxGrams, max(5, Self.next(g / step, up: up) * step))
        }
        // Within 2% of a quarter counts as on it (a label's rounded 45 g of a 45.4 g bar is 1 bar, not 0.99).
        let raw = quantity(ofGrams: g)
        let quarter = (raw * 4).rounded() / 4
        let q = quarter > 0 && abs(raw - quarter) <= 0.02 * quarter ? quarter : raw
        let step: Double
        if isOunce { step = up ? (q < 2 ? 0.5 : 1) : (q <= 2 ? 0.5 : 1) }
        else {
            let whole = isPound ? 0.25 : isMeasure ? 0.5 : 1
            step = up ? (q < 1 ? 0.25 : whole) : (q <= 1 ? 0.25 : whole)
        }
        let next = max(isOunce ? 0.5 : 0.25, Self.next(q / step, up: up) * step)
        return min(Self.maxGrams, next * grams)
    }

    /// The next grid point from `position` (in steps). Within 2% of a point counts as on it, so a label's rounded
    /// 45 g for a 45.4 g bar is "1 bar" and + goes to 2, not to 45.4 g.
    private static func next(_ position: Double, up: Bool) -> Double {
        let nearest = position.rounded()
        if abs(position - nearest) < 0.02 { return up ? nearest + 1 : nearest - 1 }
        return up ? floor(position) + 1 : ceil(position) - 1
    }

    /// Switching from `old` to this unit. Piece to piece ("1 medium" → "large", "2 bananas" → "small") keeps the count:
    /// it's the same number of bananas, a different size. Anything involving a weight or a measure (cups, tbsp)
    /// converts by weight, then snaps (`snapped`).
    func switched(_ g: Double, from old: ServingUnit) -> Double {
        let pieces = { (u: ServingUnit) in !u.isWeight && !u.isMeasure }
        guard pieces(old), pieces(self) else { return snapped(g) }
        let count = max(0.25, (old.quantity(ofGrams: g) * 4).rounded() / 4)
        return min(Self.maxGrams, count * grams)
    }

    /// Switching to this unit: whole grams for weights; for pieces, the nearest quarter (at least one quarter).
    func snapped(_ g: Double) -> Double {
        if isWeight { return max(1, g.rounded()) }
        let q = max(0.25, (quantity(ofGrams: g) * 4).rounded() / 4)
        return min(Self.maxGrams, q * grams)
    }

    // MARK: Words

    /// The number alone: "250", "8.5", "1½", "¾".
    func amountText(grams g: Double) -> String {
        if isGram { return Int(g.rounded()).formatted() }
        let q = quantity(ofGrams: g)
        if isOunce { return q.formatted(.number.precision(.fractionLength(0...1))) }
        return Self.fraction(q)
    }

    /// The unit word for that amount: "g", "bananas", "medium", "cups, sliced".
    func word(grams g: Double) -> String {
        if isWeight { return name }
        return quantity(ofGrams: g) > 1.0001 ? plural : name
    }

    /// "250 g", "3 bananas", "½ banana", "2 medium".
    func describe(grams g: Double) -> String { "\(amountText(grams: g)) \(word(grams: g))" }

    /// The picker's line: "medium · 118 g".
    var menuLabel: String {
        isWeight ? (isGram ? "Grams (g)" : isOunce ? "Ounces (oz)" : "Pounds (lb)") : "\(name) · \(Int(grams.rounded())) g"
    }

    /// Quarters as fractions: 0.25 → "¼", 1.5 → "1½", 2 → "2"; anything else to one decimal.
    static func fraction(_ q: Double) -> String {
        let quarters = (q * 4).rounded()
        guard abs(q * 4 - quarters) < 0.01 else { return q.formatted(.number.precision(.fractionLength(0...1))) }
        let whole = Int(quarters) / 4
        let part = ["", "¼", "½", "¾"][Int(quarters) % 4]
        if whole == 0 { return part.isEmpty ? "0" : part }
        return "\(whole)\(part)"
    }

    /// English plural of a unit's head word, as the server makes them: cup → cups, patty → patties, dash → dashes.
    static func pluralize(_ name: String) -> String {
        let same: Set<String> = ["small", "medium", "large", "extra large", "extra small", "jumbo", "whole", "mini", "tbsp", "tsp"]
        if same.contains(name) { return name }
        var parts = name.components(separatedBy: ",")
        var words = parts[0].components(separatedBy: " ")
        guard let last = words.last, !last.isEmpty else { return name }
        let l = last.lowercased()
        let vowels = Set("aeiou")
        let plural: String
        if same.contains(l) || (l.hasSuffix("s") && !l.hasSuffix("ss")) { plural = last }
        else if l.hasSuffix("y"), l.count > 1, !vowels.contains(l[l.index(l.endIndex, offsetBy: -2)]) { plural = last.dropLast() + "ies" }
        else if ["s", "x", "z", "ch", "sh"].contains(where: { l.hasSuffix($0) }) { plural = last + "es" }
        else if ["leaf", "loaf", "half"].contains(where: { l.hasSuffix($0) }) { plural = last.dropLast() + "ves" }
        else { plural = last + "s" }
        words[words.count - 1] = plural
        parts[0] = words.joined(separator: " ")
        return parts.joined(separator: ",")
    }

    // MARK: Building the list

    /// The units offered for a food: its own units (nearest-size first), then grams, ounces and pounds.
    static func options(_ own: [ServingUnit]) -> [ServingUnit] {
        var seen = Set<String>()
        return (own + [.gram, .ounce, .pound]).filter { $0.grams > 0 && seen.insert($0.name).inserted }
    }

    /// The unit a food opens on: a natural piece when there is one ("medium" banana, "large" egg, the scan's
    /// "banana"), else grams.
    static func preferred(in units: [ServingUnit]) -> ServingUnit? {
        for name in ["medium", "large", "whole"] { if let u = units.first(where: { $0.name == name }) { return u } }
        return nil
    }
}
