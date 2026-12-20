import Foundation

/// USDA's reference foods (Foundation, SR Legacy and FNDDS, per 100 g), carried in the app so a photo scan's foods
/// are matched in a few milliseconds instead of one or two USDA searches over the network per food (1–3 s a scan,
/// and a share of USDA's hourly limit for everyone). Built by `scripts/build_usda_pack.py` from FoodData Central's
/// downloads into `Resources/USDA/usda.tsv`; only the nutrients a meal stores are kept.
///
/// `search` ranks like USDA's own search (BM25 over the food's description, any word matching), so `PhotoMeal`'s
/// matching sees the same kind of candidate list it got from the API.
final class LocalUSDA: Sendable {
    /// Nil if the file is missing or unreadable; callers then search USDA over the network as before.
    static let shared: LocalUSDA? = {
        guard let url = Bundle.main.url(forResource: "usda", withExtension: "tsv"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return LocalUSDA(data)
    }()

    /// Loads the file off the main thread ahead of the first scan (the camera opening is a good moment).
    static func warmUp() {
        Task.detached(priority: .utility) { _ = shared }
    }

    enum Kind: UInt8, Sendable {
        case foundation, srLegacy, survey
        var dataType: String {
            switch self {
            case .foundation: return "Foundation"
            case .srLegacy: return "SR Legacy"
            case .survey: return "Survey (FNDDS)"
            }
        }
    }

    private struct Food: Sendable {
        let fdcId: Int
        let kind: Kind
        let description: String
        let listed: Int
        let nutrients: [(id: Int, value: Double)]
        let length: Int
    }

    private let foods: [Food]
    /// Word → foods whose description has it (each food once).
    private let postings: [String: [Int32]]
    private let byId: [Int: Int32]
    private let averageLength: Double

    var count: Int { foods.count }

    init?(_ data: Data) {
        var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
        guard let header = lines.first, header.starts(with: Array("#usda".utf8)) else { return nil }
        lines.removeFirst()
        let headerFields = header.split(separator: UInt8(ascii: "\t"))
        guard headerFields.count == 2 else { return nil }
        let ids = headerFields[1].split(separator: UInt8(ascii: ",")).compactMap { Int(String(decoding: $0, as: UTF8.self)) }
        guard !ids.isEmpty else { return nil }

        var foods: [Food] = []
        foods.reserveCapacity(lines.count)
        var postings: [String: [Int32]] = [:]
        var totalLength = 0
        for line in lines {
            let f = line.split(separator: UInt8(ascii: "\t"), maxSplits: 4, omittingEmptySubsequences: false)
            guard f.count == 5, let fdcId = Int(String(decoding: f[0], as: UTF8.self)),
                  let listed = Int(String(decoding: f[3], as: UTF8.self)) else { continue }
            let kind: Kind
            switch f[1].first {
            case UInt8(ascii: "F"): kind = .foundation
            case UInt8(ascii: "S"): kind = .srLegacy
            case UInt8(ascii: "N"): kind = .survey
            default: continue
            }
            let description = String(decoding: f[2], as: UTF8.self)
            var nutrients: [(id: Int, value: Double)] = []
            for pair in f[4].split(separator: UInt8(ascii: ";")) {
                guard let colon = pair.firstIndex(of: UInt8(ascii: ":")),
                      let i = Int(String(decoding: pair[pair.startIndex..<colon], as: UTF8.self)), i < ids.count,
                      let v = Double(String(decoding: pair[pair.index(after: colon)...], as: UTF8.self)) else { continue }
                nutrients.append((ids[i], v))
            }
            let words = PhotoMeal.words(description)
            let index = Int32(foods.count)
            for w in Set(words) { postings[w, default: []].append(index) }
            totalLength += words.count
            foods.append(Food(fdcId: fdcId, kind: kind, description: description, listed: listed,
                              nutrients: nutrients, length: words.count))
        }
        guard !foods.isEmpty else { return nil }
        self.foods = foods
        self.postings = postings
        var byId: [Int: Int32] = [:]
        for (i, food) in foods.enumerated() { byId[food.fdcId] = Int32(i) }
        self.byId = byId
        self.averageLength = Double(totalLength) / Double(foods.count)
    }

    /// The best `limit` foods of the given kinds for a query, best first, as the search API returns them.
    func search(_ query: String, kinds: Set<Kind>, limit: Int = 10) -> [FoodSearchResult] {
        let terms = Array(Set(PhotoMeal.words(query)))
        guard !terms.isEmpty else { return [] }
        let n = Double(foods.count)
        let k1 = 1.2, b = 0.75
        var scores: [Int32: Double] = [:]
        for term in terms {
            guard let hits = postings[term] else { continue }
            let idf = log(1 + (n - Double(hits.count) + 0.5) / (Double(hits.count) + 0.5))
            for i in hits where kinds.contains(foods[Int(i)].kind) {
                let length = Double(foods[Int(i)].length)
                scores[i, default: 0] += idf * (k1 + 1) / (1 + k1 * (1 - b + b * length / averageLength))
            }
        }
        let top = scores.sorted { a, c in
            if a.value != c.value { return a.value > c.value }
            return foods[Int(a.key)].fdcId < foods[Int(c.key)].fdcId
        }.prefix(limit)
        return top.map { result(foods[Int($0.key)]) }
    }

    /// One food by its FoodData Central ID.
    func food(fdcId: Int) -> FoodSearchResult? {
        byId[fdcId].map { result(foods[Int($0)]) }
    }

    private func result(_ food: Food) -> FoodSearchResult {
        var r = FoodSearchResult(fdcId: food.fdcId, description: food.description, dataType: food.kind.dataType,
                                 foodNutrients: food.nutrients.map { FoodNutrientItem(nutrientId: $0.id, value: $0.value) })
        r.listedNutrients = food.listed
        return r
    }
}
