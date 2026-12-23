import XCTest
import MapKit
@testable import NutriCore

/// Portions in units (bananas, large eggs, cups), editing a logged meal, the photo scan's count, and the map's
/// place filter.
final class PortionTests: XCTestCase {

    private let banana = ServingUnit(name: "banana", plural: "bananas", grams: 120)
    private let cup = ServingUnit(name: "cup, sliced", plural: "cups, sliced", grams: 150)

    // MARK: Units

    func testFractionsReadNaturally() {
        XCTAssertEqual(ServingUnit.fraction(0.25), "¼")
        XCTAssertEqual(ServingUnit.fraction(0.5), "½")
        XCTAssertEqual(ServingUnit.fraction(1.5), "1½")
        XCTAssertEqual(ServingUnit.fraction(3), "3")
        XCTAssertEqual(ServingUnit.fraction(1.3), "1.3")
    }

    func testDescribingPortions() {
        XCTAssertEqual(banana.describe(grams: 360), "3 bananas")
        XCTAssertEqual(banana.describe(grams: 60), "½ banana")
        XCTAssertEqual(banana.describe(grams: 120), "1 banana")
        XCTAssertEqual(ServingUnit.gram.describe(grams: 250), "250 g")
        XCTAssertEqual(ServingUnit.ounce.describe(grams: 28.349523125 * 8), "8 oz")
    }

    func testPiecesStepInWholesAndQuartersBelowOne() {
        XCTAssertEqual(banana.stepped(120, up: true), 240)          // 1 → 2 bananas
        XCTAssertEqual(banana.stepped(240, up: false), 120)         // 2 → 1
        XCTAssertEqual(banana.stepped(120, up: false), 90)          // 1 → ¾
        XCTAssertEqual(banana.stepped(30, up: false), 30)           // never below ¼
        XCTAssertEqual(banana.stepped(90, up: true), 120)           // ¾ → 1
        XCTAssertEqual(banana.stepped(140, up: true), 240)          // off-grid snaps up to the next whole
    }

    func testCupsStepInHalves() {
        XCTAssertEqual(cup.stepped(150, up: true), 225)
        XCTAssertEqual(cup.stepped(225, up: false), 150)
    }

    func testGramsStepIn25sAnd5sAtTheBottom() {
        XCTAssertEqual(ServingUnit.gram.stepped(100, up: true), 125)
        XCTAssertEqual(ServingUnit.gram.stepped(110, up: true), 125)   // snaps to the grid
        XCTAssertEqual(ServingUnit.gram.stepped(25, up: false), 20)
        XCTAssertEqual(ServingUnit.gram.stepped(5, up: false), 5)
        XCTAssertEqual(ServingUnit.gram.stepped(3000, up: true), 3000)
    }

    func testSwitchingUnitSnapsToQuartersAndKeepsWeights() {
        XCTAssertEqual(banana.snapped(354), 360)                     // 2.95 bananas → 3
        XCTAssertEqual(banana.snapped(10), 30)                       // at least a quarter
        XCTAssertEqual(ServingUnit.gram.snapped(354.4), 354)
    }

    func testSwitchingSizeKeepsTheCount() {
        let medium = ServingUnit(name: "medium", plural: "medium", grams: 118)
        let large = ServingUnit(name: "large", plural: "large", grams: 136)
        XCTAssertEqual(large.switched(118, from: medium), 136)          // 1 medium → 1 large
        XCTAssertEqual(large.switched(236, from: medium), 272)          // 2 medium → 2 large
        XCTAssertEqual(cup.switched(118, from: medium), 112.5)          // 1 medium → ¾ cup, by weight
        XCTAssertEqual(ServingUnit.gram.switched(118, from: medium), 118)
        XCTAssertEqual(medium.switched(250, from: .gram), 236)          // 250 g → 2 medium (nearest quarter)
    }

    func testUnitOptionsListOwnUnitsThenWeightsWithoutDuplicates() {
        let options = ServingUnit.options([banana, banana, .gram])
        XCTAssertEqual(options.map(\.name), ["banana", "g", "oz", "lb"])
        XCTAssertEqual(ServingUnit.preferred(in: [cup, ServingUnit(name: "medium", plural: "medium", grams: 118)])?.name, "medium")
        XCTAssertNil(ServingUnit.preferred(in: [cup]))
    }

    func testPlurals() {
        XCTAssertEqual(ServingUnit.pluralize("patty"), "patties")
        XCTAssertEqual(ServingUnit.pluralize("dash"), "dashes")
        XCTAssertEqual(ServingUnit.pluralize("cup, sliced"), "cups, sliced")
        XCTAssertEqual(ServingUnit.pluralize("large"), "large")
        XCTAssertEqual(ServingUnit.pluralize("egg yolk"), "egg yolks")
    }

    // MARK: Packaged food label units

    private func branded(_ text: String?, size: Double = 45, unit: String = "g") -> FoodSearchResult {
        var food = FoodSearchResult(fdcId: 1, description: "Bar", dataType: "Branded", servingSize: size,
                                    servingSizeUnit: unit, foodNutrients: [])
        food.householdServingFullText = text
        return food
    }

    func testLabelServingBecomesAUnit() {
        XCTAssertEqual(branded("1 BAR").householdUnit, ServingUnit(name: "bar", plural: "bars", grams: 45))
        XCTAssertEqual(branded("3 PIECES", size: 30).householdUnit, ServingUnit(name: "piece", plural: "pieces", grams: 10))
        XCTAssertEqual(branded("1/2 CUP", size: 60).householdUnit?.grams, 120)
        XCTAssertNil(branded("1 ONZ", size: 28).householdUnit)     // a weight, already offered as oz
        XCTAssertNil(branded("1 BAR", unit: "MLT").householdUnit)  // serving not in grams
        XCTAssertNil(branded(nil).householdUnit)
        XCTAssertEqual(branded("2 PIECES (30 g)", size: 30).householdUnit, ServingUnit(name: "piece", plural: "pieces", grams: 15))
        XCTAssertEqual(branded("1 1/2 CUP", size: 60).householdUnit, ServingUnit(name: "cup", plural: "cups", grams: 40))
        XCTAssertNil(branded("ABOUT 3 PIECES").householdUnit)
    }

    func testNearlyOnTheGridStepsFromTheGrid() {
        let bar = ServingUnit(name: "bar", plural: "bars", grams: 45.4)
        XCTAssertEqual(bar.stepped(45, up: true), 90.8)      // label rounded to 45 g: 1 bar → 2 bars
        XCTAssertEqual(bar.stepped(45, up: false), 34.05, accuracy: 0.001)   // 1 → ¾
        XCTAssertEqual(ServingUnit.gram.stepped(99.9, up: true), 125)
    }

    // MARK: Editing a logged meal

    func testResizingScalesEveryNutrient() {
        let food = FoodSearchResult(fdcId: 1, description: "Bananas, raw", dataType: "SR Legacy", foodNutrients: [
            FoodNutrientItem(nutrientId: 1008, value: 89), FoodNutrientItem(nutrientId: 1003, value: 1.1),
            FoodNutrientItem(nutrientId: 1092, value: 358), FoodNutrientItem(nutrientId: 1175, value: 0.4),
        ])
        let meal = MealEntry(from: food, servingSize: 118)
        meal.unit = ServingUnit(name: "medium", plural: "medium", grams: 118)
        meal.resize(to: 354)
        XCTAssertEqual(meal.servingSize, 354)
        XCTAssertEqual(meal.calories, 89 * 3.54, accuracy: 0.001)
        XCTAssertEqual(meal.protein, 1.1 * 3.54, accuracy: 0.001)
        XCTAssertEqual(meal.potassium, 358 * 3.54, accuracy: 0.001)
        XCTAssertEqual(meal.vitaminB6, 0.4 * 3.54, accuracy: 0.001)
        XCTAssertEqual(meal.amountText, "3 medium")
    }

    func testGramsRoundTripThroughTheUnitFields() {
        let meal = MealEntry()
        meal.unit = banana
        XCTAssertEqual(meal.unit, banana)
        meal.unit = .gram
        XCTAssertEqual(meal.unitName, "")
        XCTAssertTrue(meal.unit.isGram)
    }

    // MARK: Photo scan counts

    func testScanCountBecomesAUnit() throws {
        let items = try PhotoMeal.parse(#"{"items":[{"name":"Bananas","usdaQuery":"Bananas, raw","grams":360,"count":3,"unit":"banana","unitPlural":"bananas","raw":true,"kcal":320,"protein":4,"carbs":82,"fat":1},{"name":"Ground beef","usdaQuery":"Beef, ground, raw","grams":200,"count":0,"unit":"","unitPlural":"","raw":true,"kcal":500,"protein":40,"carbs":0,"fat":35}]}"#)
        XCTAssertEqual(items[0].servingUnit, banana)
        XCTAssertEqual(items[0].servingUnit?.describe(grams: 360), "3 bananas")
        XCTAssertNil(items[1].servingUnit)
    }

    func testOlderScanRepliesWithoutCountsStillParse() throws {
        let items = try PhotoMeal.parse(#"{"items":[{"name":"Steak","usdaQuery":"Beef, raw","grams":200,"raw":true,"kcal":500,"protein":40,"carbs":0,"fat":35}]}"#)
        XCTAssertEqual(items.count, 1)
        XCTAssertNil(items[0].servingUnit)
    }

    // MARK: Map places (names from real Apple Maps results around Madison and Lancaster)

    private func keep(_ name: String, _ category: MKPointOfInterestCategory?, _ kind: PlaceKind) -> Bool {
        PlaceFilter.keep(name: name, category: category, kind: kind)
    }

    func testInsuranceAndFarmSupplyAreNotFarms() {
        for name in ["Patrick Marsden - State Farm Insurance Agent", "Blain's Farm & Fleet", "Fleet Farm",
                     "Bird in Hand Farm Supply", "Farm and Ranch Depot", "Stoltzfus Farm Service Inc.",
                     "CaPaul's Christmas Tree Farm", "Pope Farm Conservancy", "Cherry Crest Adventure Farm",
                     "Emmons Blaine Arlington Dairy Research Center", "Horticulture Building"] {
            XCTAssertFalse(keep(name, nil, .farm), name)
            XCTAssertFalse(keep(name, .store, .farm), name)
        }
        XCTAssertFalse(keep("Schumacher Farm Park", .park, .farm))
    }

    func testRealFarmsAreKept() {
        for name in ["Vitruvian Farms", "Enchanted Valley Acres", "Misty Creek Goat Dairy", "Englewood Grass-Fed Beef",
                     "Old Homestead Farm", "Westfield Egg Farms", "Emily's Ten Oaks Ranch"] {
            XCTAssertTrue(keep(name, nil, .farm), name)
        }
        XCTAssertTrue(keep("Grandad’s Farm Stop", .foodMarket, .farm))
        XCTAssertTrue(keep("Warm Belly Farm and Garden Center", .store, .farm))
        XCTAssertFalse(keep("Woodman's Market", .foodMarket, .farm))   // a shop that doesn't say it's a farm
    }

    func testWholeWordsOnly() {
        XCTAssertTrue(keep("Parker Family Farm", nil, .farm))           // "park" is blocked, "Parker" isn't
        XCTAssertTrue(keep("Madison Public Market", .foodMarket, .market))   // "pub" is blocked, "Public" isn't
        XCTAssertTrue(keep("Old Homestead Farm", nil, .farm))           // "home" is blocked, "Homestead" isn't
        XCTAssertTrue(keep("Double Bar Ranch", nil, .farm))             // cattle brands aren't bars
        XCTAssertFalse(keep("Ranch House Bar & Grill", .restaurant, .farm))
    }

    func testMeasuresAreWholeWords() {
        XCTAssertTrue(cup.isMeasure)
        XCTAssertTrue(ServingUnit(name: "tbsp", plural: "tbsp", grams: 14).isMeasure)
        XCTAssertTrue(ServingUnit(name: "fl oz", plural: "fl oz", grams: 30).isMeasure)
        XCTAssertFalse(ServingUnit(name: "cupcake", plural: "cupcakes", grams: 60).isMeasure)
        XCTAssertFalse(ServingUnit(name: "flatbread", plural: "flatbreads", grams: 60).isMeasure)
        XCTAssertFalse(banana.isMeasure)
    }

    func testOrganicExcludesRestaurantsSupplementsAndFarmersMarkets() {
        XCTAssertFalse(keep("Sa-Bai Thong Thai Cuisine", .restaurant, .organic))
        XCTAssertFalse(keep("The Vitamin Shoppe", .store, .organic))
        XCTAssertFalse(keep("Apex Nutrition", .foodMarket, .organic))
        XCTAssertFalse(keep("Hy-Vee Pickup", .foodMarket, .organic))
        XCTAssertFalse(keep("Monroe Street Farmers’ Market", .foodMarket, .organic))
        XCTAssertTrue(keep("Willy Street Co-op", .foodMarket, .organic))
    }

    func testButchersAndMarkets() {
        XCTAssertTrue(keep("Underground Meats", .foodMarket, .butcher))
        XCTAssertTrue(keep("Farmersville Butcher Shop", nil, .butcher))
        XCTAssertFalse(keep("Sushi Express", .restaurant, .butcher))
        XCTAssertTrue(keep("Dane County Farmers’ Market", .foodMarket, .market))
        XCTAssertFalse(keep("Hilldale Shopping Center", .store, .market))
    }

    func testCleanKeepsRadiusDropsDuplicatesSortsNearestFirst() {
        let here = CLLocation(latitude: 43.0731, longitude: -89.4012)
        func item(_ name: String, _ dLat: Double) -> MKMapItem {
            let mapItem = MKMapItem(placemark: MKPlacemark(coordinate: .init(latitude: 43.0731 + dLat, longitude: -89.4012)))
            mapItem.name = name
            return mapItem
        }
        let items = [item("Far Farm", 0.6), item("Near Farm", 0.01), item("Mid Farm", 0.1), item("Mid Farm", 0.1005),
                     item("Too Far Farm", 0.5)]  // 0.5° ≈ 55 km: beyond the farm radius
        let names = PlaceSearch.clean(items, kind: .farm, center: here).map(\.name)
        XCTAssertEqual(names, ["Near Farm", "Mid Farm"])
    }
}
