import Foundation
import MapKit

/// Real food sources near the person: several targeted Apple Maps searches per kind, merged, cleaned of look-alikes
/// (insurance agents called "State Farm", farm-supply chains, Christmas tree farms, parks, supplement shops),
/// de-duplicated, kept within the radius, nearest first.
///
/// Apple Maps has no "farm" category — real farms come back uncategorised — so a farm is kept on its name. Every
/// rule is a pure function, tested in `PortionTests`.
enum PlaceKind: String, CaseIterable, Identifiable, Sendable {
    case farm, butcher, market, organic

    var id: String { rawValue }

    /// The chip under the map.
    var title: String {
        switch self {
        case .farm: "Farms"
        case .butcher: "Butchers"
        case .market: "Markets"
        case .organic: "Organic"
        }
    }

    /// One place, in the header ("12 FARMS WITHIN 20 KM").
    var noun: (one: String, many: String) {
        switch self {
        case .farm: ("farm", "farms")
        case .butcher: ("butcher", "butchers")
        case .market: ("market", "markets")
        case .organic: ("shop", "shops")
        }
    }

    /// How far to look. Farms are out of town, so they get a wider circle than shops.
    var radiusMeters: CLLocationDistance { self == .farm ? 50_000 : 20_000 }

    /// What's asked of Apple Maps. Each search returns at most 25 places, so a few narrow ones find far more real
    /// sources than one broad one. Apple allows about 50 searches a minute per device: 16 in all, cached per kind.
    var queries: [String] {
        switch self {
        case .farm: ["farm", "dairy farm", "beef farm", "grass fed beef", "farm store", "ranch", "egg farm"]
        case .butcher: ["butcher", "meat market", "meat locker"]
        case .market: ["farmers market", "farm market", "farm stand"]
        case .organic: ["food co-op", "natural foods", "organic grocery"]
        }
    }

    /// The Apple Maps categories a real place of this kind can carry (`nil` means uncategorised, which is most farms).
    func allows(_ category: MKPointOfInterestCategory?) -> Bool {
        guard let category else { return self != .organic }   // shops are categorised; farms and stalls often aren't
        switch self {
        case .farm: return [.foodMarket, .store].contains(category)
        case .butcher: return [.foodMarket, .store].contains(category)
        case .market: return [.foodMarket].contains(category)
        case .organic: return [.foodMarket].contains(category)
        }
    }
}

enum PlaceFilter {
    // Terms match whole words (a plural "s" allowed), so "park" never catches "Parker Farms" and "pub" never
    // catches "Public Market". A trailing "*" matches any word starting with it ("veterinar*": veterinary, -ian).

    /// Names that are never a food source, whatever the search matched on.
    static let blocked: [String] = [
        // "Farm" in the name, but not a farm
        "insurance", "state farm", "agent", "agency", "farm bureau", "farm credit", "farmers union", "credit union",
        "farm & fleet", "farm and fleet", "fleet farm", "tractor supply", "farm equipment", "implement",
        "supply", "supplies", "service", "depot", "feed mill", "adventure", "corn maze",
        "christmas", "tree farm", "pumpkin", "sod farm", "solar farm", "wind farm", "server farm",
        "conservancy", "park", "preserve", "golf", "apartment", "condo", "realty", "real estate", "home",
        "church", "school", "university", "college", "research", "building", "museum", "library", "wedding", "event venue",
        "campground", "stable", "equestrian", "riding", "horse", "kennel", "veterinar*", "animal hospital",
        "nursery", "greenhouse", "landscap*", "lawn", "tree service", "winery", "vineyard", "brewery", "distillery",
        "farmhouse", "farm table", "farm to table",
        // shops that aren't food
        "pharma*", "vitamin", "supplement", "nutrition", "gnc", "pickup", "dispensary", "cbd", "pet", "pets",
        // eating out, not buying food
        "restaurant", "cafe", "café", "bistro", "grill", "pizza", "tavern", "pub", "cuisine", "kitchen",
        "bakery", "coffee", "taqueria", "sushi",
        // ("bar" isn't listed: bars are already out by category, and ranches are named for brands, "Double Bar Ranch")
    ]

    /// A farm has to say what it is: uncategorised places are only kept when the name sounds like one.
    static let farmWords: [String] = [
        "farm", "acres", "ranch", "dairy", "creamery", "orchard", "homestead", "pasture*", "meadow", "grassfed",
        "grass fed", "beef", "cattle", "livestock", "poultry", "egg", "hens", "pork", "lamb", "bison",
        "elk", "venison", "goat", "sheep", "honey", "apiar*", "produce", "harvest", "garden", "csa",
    ]

    static let butcherWords: [String] = [
        "meat", "butcher", "sausage", "locker", "provision", "beef", "pork", "processing", "packing", "smokehouse",
        "deli", "market", "halal", "carnicer*", "charcut*", "prime",
    ]

    static let marketWords: [String] = ["market", "farm stand", "farmstand", "farm stop", "co op", "coop"]

    /// Lowercase words separated by single spaces, padded: "Blain's Farm & Fleet" → " blain s farm & fleet ".
    static func normalized(_ name: String) -> String {
        let spaced = name.lowercased().map { $0.isLetter || $0.isNumber || $0 == "&" ? $0 : " " }
        return " " + String(spaced).split(separator: " ").joined(separator: " ") + " "
    }

    static func matches(_ n: String, _ term: String) -> Bool {
        if term.hasSuffix("*") { return n.contains(" " + term.dropLast()) }
        return n.contains(" \(term) ") || n.contains(" \(term)s ")
    }

    /// True when a place with this name and category is a real source of this kind.
    static func keep(name: String, category: MKPointOfInterestCategory?, kind: PlaceKind) -> Bool {
        let n = normalized(name)
        if blocked.contains(where: { matches(n, $0) }) { return false }
        guard kind.allows(category) else { return false }
        switch kind {
        case .farm:
            // A shop only counts as a farm when its name says so (Grandad's Farm Stop, Warm Belly Farm).
            return farmWords.contains(where: { matches(n, $0) })
        case .butcher:
            return category == .foodMarket || butcherWords.contains(where: { matches(n, $0) })
        case .market:
            return marketWords.contains(where: { matches(n, $0) })
        case .organic:
            // Farmers markets have their own chip.
            return !matches(n, "farmers market") && !matches(n, "farmer s market")
        }
    }

    /// Same place twice (two searches found it, or Apple lists it twice): same name within 150 m.
    static func dedupeKey(name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

enum PlaceSearch {
    /// Runs every query for the kind in parallel, then filters, de-duplicates and sorts nearest first.
    static func find(_ kind: PlaceKind, near center: CLLocation) async throws -> [MKMapItem] {
        let region = MKCoordinateRegion(center: center.coordinate,
                                        latitudinalMeters: kind.radiusMeters * 2, longitudinalMeters: kind.radiusMeters * 2)
        var failures = 0
        let batches = await withTaskGroup(of: [MKMapItem]?.self) { group in
            for query in kind.queries {
                group.addTask {
                    let request = MKLocalSearch.Request()
                    request.naturalLanguageQuery = query
                    request.region = region
                    request.resultTypes = .pointOfInterest
                    do { return try await MKLocalSearch(request: request).start().mapItems }
                    // "Nothing matched" is an empty answer, not a failure (rural areas, narrow searches).
                    catch let error as MKError where error.code == .placemarkNotFound { return [] }
                    catch { return nil }
                }
            }
            var all: [[MKMapItem]] = []
            for await batch in group {
                if let batch { all.append(batch) } else { failures += 1 }
            }
            return all
        }
        // Only an error when nothing came back at all (offline), not when one narrow search found nothing.
        if failures == kind.queries.count { throw URLError(.notConnectedToInternet) }
        return clean(batches.flatMap { $0 }, kind: kind, center: center)
    }

    static func clean(_ items: [MKMapItem], kind: PlaceKind, center: CLLocation) -> [MKMapItem] {
        var kept: [(item: MKMapItem, distance: CLLocationDistance, key: String)] = []
        for item in items {
            guard let name = item.name, let location = item.placemark.location else { continue }
            let distance = center.distance(from: location)
            guard distance <= kind.radiusMeters,
                  PlaceFilter.keep(name: name, category: item.pointOfInterestCategory, kind: kind) else { continue }
            let key = PlaceFilter.dedupeKey(name: name)
            let duplicate = kept.contains { other in
                other.key == key && (other.item.placemark.location?.distance(from: location) ?? .infinity) < 150
            }
            if !duplicate { kept.append((item, distance, key)) }
        }
        return kept.sorted { $0.distance < $1.distance }.map(\.item)
    }
}
