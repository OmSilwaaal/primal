import Foundation
import HealthKit

@MainActor
class HealthKitManager: ObservableObject {
    static let shared = HealthKitManager()
    let healthStore = HKHealthStore()
    private static let requestedKey = "healthKitAuthorizationRequested.v2"
    
    @Published var isAuthorized = false
    @Published var todaySteps: Double = 0
    @Published var todayActiveEnergy: Double = 0
    
    private init() {
        checkAuthorizationStatus()
    }
    
    // MARK: - Types to Read/Write
    private var typesToRead: Set<HKObjectType> {
        return [
            HKObjectType.quantityType(forIdentifier: .stepCount)!,
            HKObjectType.quantityType(forIdentifier: .activeEnergyBurned)!,
            HKObjectType.quantityType(forIdentifier: .timeInDaylight)!,
            HKObjectType.quantityType(forIdentifier: .bodyMass)!,
            HKObjectType.quantityType(forIdentifier: .bodyFatPercentage)!,
            HKObjectType.quantityType(forIdentifier: .waistCircumference)!,
            HKObjectType.quantityType(forIdentifier: .bloodPressureSystolic)!,
            HKObjectType.quantityType(forIdentifier: .bloodPressureDiastolic)!,
            HKObjectType.quantityType(forIdentifier: .restingHeartRate)!,
            HKObjectType.quantityType(forIdentifier: .heartRateVariabilitySDNN)!,
            HKObjectType.quantityType(forIdentifier: .bloodGlucose)!,
            HKCategoryType(.sleepAnalysis),
            HKObjectType.workoutType(),
        ]
    }
    
    private var typesToWrite: Set<HKSampleType> {
        return [
            HKObjectType.quantityType(forIdentifier: .dietaryEnergyConsumed)!,
            HKObjectType.quantityType(forIdentifier: .dietaryProtein)!,
            HKObjectType.quantityType(forIdentifier: .dietaryWater)!
        ]
    }
    
    // MARK: - Authorization
    func requestAuthorization() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        
        try await healthStore.requestAuthorization(toShare: typesToWrite, read: typesToRead)
        UserDefaults.standard.set(true, forKey: Self.requestedKey)
        UserDefaults.standard.set(true, forKey: Self.askedForSleepKey)   // the same request covers sleep and workouts
        checkAuthorizationStatus()
        
        if isAuthorized {
            await fetchTodayData()
        }
    }
    
    private func checkAuthorizationStatus() {
        // HealthKit never reveals read permission, and stepCount is read-only here, so its status stays
        // .notDetermined forever. Remember that we asked instead; queries simply return 0 if access was denied.
        isAuthorized = HKHealthStore.isHealthDataAvailable() && UserDefaults.standard.bool(forKey: Self.requestedKey)
    }
    
    // MARK: - Read Data
    func fetchTodayData() async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demoHealth") { todaySteps = HealthDay.demo.steps; todayActiveEnergy = 986; return }
        #endif
        guard isAuthorized else { return }
        
        async let steps = fetchQuantity(for: .stepCount, unit: HKUnit.count())
        async let energy = fetchQuantity(for: .activeEnergyBurned, unit: HKUnit.kilocalorie())
        
        let fetchedSteps = await steps
        let fetchedEnergy = await energy
        
        todaySteps = fetchedSteps
        todayActiveEnergy = fetchedEnergy
    }
    
    private func fetchQuantity(for identifier: HKQuantityTypeIdentifier, unit: HKUnit) async -> Double {
        return await withCheckedContinuation { continuation in
            guard let quantityType = HKObjectType.quantityType(forIdentifier: identifier) else {
                continuation.resume(returning: 0)
                return
            }
            
            let calendar = Calendar.current
            let now = Date()
            let startOfDay = calendar.startOfDay(for: now)
            let predicate = HKQuery.predicateForSamples(withStart: startOfDay, end: now, options: .strictStartDate)
            
            let query = HKStatisticsQuery(quantityType: quantityType, quantitySamplePredicate: predicate, options: .cumulativeSum) { _, result, _ in
                guard let sum = result?.sumQuantity() else {
                    continuation.resume(returning: 0)
                    return
                }
                continuation.resume(returning: sum.doubleValue(for: unit))
            }
            
            healthStore.execute(query)
        }
    }
    
    // MARK: - Write Data
    /// Tags each dietary sample with the meal it came from, so deleting the meal can remove it from Health too.
    static let mealIDKey = "VitalisMealID"

    private static func metadata(_ mealID: UUID?) -> [String: Any]? {
        mealID.map { [mealIDKey: $0.uuidString] }
    }

    /// Each meal's Health changes run one after another (an edit's delete-then-write, a later edit, a removal), so a
    /// quick second edit can't double-count and a removal right after an edit can't leave the edit's samples behind.
    private var mealChains: [UUID: Task<Void, Never>] = [:]

    private func chain(_ mealID: UUID, _ work: @escaping @MainActor () async -> Void) {
        let previous = mealChains[mealID]
        let task = Task { @MainActor in
            await previous?.value
            await work()
        }
        mealChains[mealID] = task
        Task { @MainActor [weak self] in
            await task.value
            if self?.mealChains[mealID] == task { self?.mealChains[mealID] = nil }
        }
    }

    private func removeSamples(forMeal mealID: UUID) async {
        let predicate = HKQuery.predicateForObjects(withMetadataKey: Self.mealIDKey, allowedValues: [mealID.uuidString])
        for id in [HKQuantityTypeIdentifier.dietaryEnergyConsumed, .dietaryProtein] {
            guard let type = HKObjectType.quantityType(forIdentifier: id),
                  healthStore.authorizationStatus(for: type) == .sharingAuthorized else { continue }
            do { _ = try await healthStore.deleteObjects(of: type, predicate: predicate) }
            catch { print("Error removing \(id.rawValue) from HealthKit: \(error)") }
        }
    }

    /// Removes the energy and protein samples saved for a meal (when it's deleted).
    func deleteDietarySamples(forMeal mealID: UUID) {
        guard isAuthorized else { return }
        chain(mealID) { [weak self] in await self?.removeSamples(forMeal: mealID) }
    }

    /// An edited meal: its old samples are removed first and the new ones written after, so the removal (which
    /// matches on the meal's id) can never catch the new ones.
    func replaceDietarySamples(forMeal mealID: UUID, calories: Double, protein: Double, date: Date) {
        guard isAuthorized else { return }
        chain(mealID) { [weak self] in
            guard let self else { return }
            await removeSamples(forMeal: mealID)
            await saveSample(.dietaryEnergyConsumed, HKQuantity(unit: .kilocalorie(), doubleValue: calories), date, mealID)
            await saveSample(.dietaryProtein, HKQuantity(unit: .gram(), doubleValue: protein), date, mealID)
        }
    }

    /// A newly logged meal's energy and protein, in the meal's chain (so removing it right away removes these too).
    func saveMealSamples(forMeal mealID: UUID, calories: Double, protein: Double, date: Date) {
        guard isAuthorized else { return }
        chain(mealID) { [weak self] in
            await self?.saveSample(.dietaryEnergyConsumed, HKQuantity(unit: .kilocalorie(), doubleValue: calories), date, mealID)
            await self?.saveSample(.dietaryProtein, HKQuantity(unit: .gram(), doubleValue: protein), date, mealID)
        }
    }

    /// Waits for the write to land, so the next change in the meal's chain sees it.
    private func saveSample(_ id: HKQuantityTypeIdentifier, _ quantity: HKQuantity, _ date: Date, _ mealID: UUID) async {
        guard let type = HKObjectType.quantityType(forIdentifier: id), quantity.doubleValue(for: id == .dietaryProtein ? .gram() : .kilocalorie()) > 0,
              healthStore.authorizationStatus(for: type) == .sharingAuthorized else { return }
        let sample = HKQuantitySample(type: type, quantity: quantity, start: date, end: date, metadata: Self.metadata(mealID))
        do { try await healthStore.save(sample) }
        catch { print("Error saving \(id.rawValue) to HealthKit: \(error)") }
    }

    func saveDietaryWater(ounces: Double, date: Date = Date()) {
        guard isAuthorized, ounces > 0, let waterType = HKObjectType.quantityType(forIdentifier: .dietaryWater),
              healthStore.authorizationStatus(for: waterType) == .sharingAuthorized else { return }
        // 1 fl oz = 29.5735 mL
        let ml = ounces * 29.5735
        let quantity = HKQuantity(unit: HKUnit.literUnit(with: .milli), doubleValue: ml)
        let sample = HKQuantitySample(type: waterType, quantity: quantity, start: date, end: date)
        healthStore.save(sample) { _, error in
            if let error = error { print("Error saving water to HealthKit: \(error)") }
        }
    }

    /// Takes back water added by mistake: today's newest samples from this app go first, and one only partly taken
    /// back is written again at what's left.
    func removeDietaryWater(ounces: Double) {
        guard isAuthorized, ounces > 0, let type = HKObjectType.quantityType(forIdentifier: .dietaryWater),
              healthStore.authorizationStatus(for: type) == .sharingAuthorized else { return }
        let today = HKQuery.predicateForSamples(withStart: Calendar.current.startOfDay(for: .now), end: nil)
        let mine = HKQuery.predicateForObjects(from: HKSource.default())
        let query = HKSampleQuery(sampleType: type, predicate: NSCompoundPredicate(andPredicateWithSubpredicates: [today, mine]),
                                  limit: HKObjectQueryNoLimit,
                                  sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { [weak self] _, samples, _ in
            Task { @MainActor in
                guard let self else { return }
                var left = ounces * 29.5735
                var gone: [HKSample] = [], partial: (ml: Double, date: Date)?
                for case let sample as HKQuantitySample in samples ?? [] where left > 0.5 {
                    let ml = sample.quantity.doubleValue(for: .literUnit(with: .milli))
                    gone.append(sample)
                    if ml > left + 0.5 { partial = (ml - left, sample.startDate) }
                    left -= ml
                }
                guard !gone.isEmpty, (try? await self.healthStore.delete(gone)) != nil else { return }
                if let partial { self.saveDietaryWater(ounces: partial.ml / 29.5735, date: partial.date) }
            }
        }
        healthStore.execute(query)
    }

    // MARK: - Daylight (Apple Watch "Time in Daylight")
    /// Minutes of daylight per calendar day for the last `days` days (oldest first).
    func dailyDaylightMinutes(days: Int) async -> [Date: Double] {
        guard isAuthorized, let type = HKObjectType.quantityType(forIdentifier: .timeInDaylight) else { return [:] }
        let cal = Calendar.current
        let start = cal.date(byAdding: .day, value: -(days - 1), to: cal.startOfDay(for: Date())) ?? Date()
        return await withCheckedContinuation { continuation in
            let q = HKStatisticsCollectionQuery(quantityType: type,
                                                quantitySamplePredicate: HKQuery.predicateForSamples(withStart: start, end: Date()),
                                                options: .cumulativeSum, anchorDate: start,
                                                intervalComponents: DateComponents(day: 1))
            q.initialResultsHandler = { _, collection, _ in
                var out: [Date: Double] = [:]
                collection?.enumerateStatistics(from: start, to: Date()) { stat, _ in
                    if let sum = stat.sumQuantity() { out[stat.startDate] = sum.doubleValue(for: .minute()) }
                }
                continuation.resume(returning: out)
            }
            healthStore.execute(q)
        }
    }

    // MARK: - Biomarker import
    struct ImportedReading { let kind: BiomarkerKind; let date: Date; let value: Double }

    /// Latest samples (one per day per type) from Health for body measures, BP, HR, HRV and glucose.
    func importBiomarkers(days: Int = 90) async -> [ImportedReading] {
        guard isAuthorized else { return [] }
        let specs: [(HKQuantityTypeIdentifier, HKUnit, BiomarkerKind, Double)] = [
            (.bodyMass, .gramUnit(with: .kilo), .weight, 1),
            (.bodyFatPercentage, .percent(), .bodyFat, 100),
            (.waistCircumference, .meterUnit(with: .centi), .waist, 1),
            (.bloodPressureSystolic, .millimeterOfMercury(), .systolic, 1),
            (.bloodPressureDiastolic, .millimeterOfMercury(), .diastolic, 1),
            (.restingHeartRate, HKUnit.count().unitDivided(by: .minute()), .restingHR, 1),
            (.heartRateVariabilitySDNN, .secondUnit(with: .milli), .hrv, 1),
            (.bloodGlucose, HKUnit(from: "mg/dL"), .fastingGlucose, 1),
        ]
        let start = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        var out: [ImportedReading] = []
        for (id, unit, kind, scale) in specs {
            guard let type = HKObjectType.quantityType(forIdentifier: id) else { continue }
            let samples: [HKQuantitySample] = await withCheckedContinuation { continuation in
                let q = HKSampleQuery(sampleType: type,
                                      predicate: HKQuery.predicateForSamples(withStart: start, end: Date()),
                                      limit: 200,
                                      sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]) { _, r, _ in
                    continuation.resume(returning: (r as? [HKQuantitySample]) ?? [])
                }
                healthStore.execute(q)
            }
            var seenDays = Set<Date>()
            for s in samples {
                let day = Calendar.current.startOfDay(for: s.endDate)
                guard seenDays.insert(day).inserted else { continue }
                out.append(ImportedReading(kind: kind, date: s.endDate, value: s.quantity.doubleValue(for: unit) * scale))
            }
        }
        return out
    }
}
