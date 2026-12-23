import Foundation
import HealthKit

/// Sleep, recovery and movement from Apple Health, which is also where Oura, WHOOP, Garmin and others put theirs.
/// Read on this iPhone, shown on this iPhone.
struct HealthDay: Equatable {
    struct Night: Equatable, Identifiable {
        /// The morning it ended.
        let day: Date
        var asleep: TimeInterval = 0, deep: TimeInterval = 0, rem: TimeInterval = 0, core: TimeInterval = 0
        var id: Date { day }
    }
    struct Workout: Equatable, Identifiable {
        let id: UUID, name: String, icon: String, start: Date, minutes: Double, kcal: Double
    }
    enum Recovery: Equatable { case good, usual, low }

    var steps = 0.0
    var burned = 0.0
    /// The last seven nights with sleep recorded, oldest first.
    var nights: [Night] = []
    var workouts: [Workout] = []
    /// Latest reading and this person's usual (the middle of the 30 days before).
    var hrv: (now: Double, usual: Double)?
    var restingHR: (now: Double, usual: Double)?
    /// Apps and devices the readings came from.
    var sources: [String] = []

    var lastNight: Night? { nights.last.flatMap { Calendar.current.isDateInToday($0.day) ? $0 : nil } }
    var averageSleep: TimeInterval? { nights.isEmpty ? nil : nights.reduce(0) { $0 + $1.asleep } / Double(nights.count) }
    var isEmpty: Bool { steps < 1 && burned < 1 && nights.isEmpty && workouts.isEmpty && hrv == nil && restingHR == nil }

    /// Each reading against the person's own usual: heart rate variability higher and resting heart rate lower than
    /// usual is a rested body. Nil without a month to compare with.
    var recovery: Recovery? {
        var points: [Int] = []
        if let hrv { points.append(hrv.now > hrv.usual * 1.1 ? 1 : hrv.now < hrv.usual * 0.85 ? -1 : 0) }
        if let restingHR { points.append(restingHR.now < restingHR.usual - 2 ? 1 : restingHR.now > restingHR.usual + 4 ? -1 : 0) }
        guard !points.isEmpty else { return nil }
        let sum = points.reduce(0, +)
        return sum > 0 ? .good : sum < 0 ? .low : .usual
    }

    static func == (a: HealthDay, b: HealthDay) -> Bool {
        a.steps == b.steps && a.burned == b.burned && a.nights == b.nights && a.workouts == b.workouts && a.sources == b.sources
            && a.hrv?.now == b.hrv?.now && a.restingHR?.now == b.restingHR?.now
    }

    // MARK: - Working it out

    struct Stretch { enum Stage { case deep, rem, core, other }; let start: Date, end: Date, stage: Stage }

    /// Time covered by any of the stretches: a watch and a ring recording the same night count once.
    static func covered(_ stretches: [(Date, Date)]) -> TimeInterval {
        var total = 0.0, reach = Date.distantPast
        for (a, b) in stretches.sorted(by: { $0.0 < $1.0 }) where b > reach {
            total += b.timeIntervalSince(max(a, reach)); reach = b
        }
        return total
    }

    /// Sleep by the morning it ended; anything after 6 pm belongs to the next one.
    static func nights(from stretches: [Stretch], calendar: Calendar = .current) -> [Night] {
        let byDay = Dictionary(grouping: stretches) { calendar.startOfDay(for: $0.end.addingTimeInterval(6 * 3600)) }
        return byDay.map { day, all in
            func time(_ s: Stretch.Stage?) -> TimeInterval { covered(all.filter { s == nil || $0.stage == s }.map { ($0.start, $0.end) }) }
            return Night(day: day, asleep: time(nil), deep: time(.deep), rem: time(.rem), core: time(.core))
        }
        .filter { $0.asleep >= 30 * 60 }
        .sorted { $0.day < $1.day }
    }

    /// The newest day (today or yesterday) against the middle of the days before it; nil with under a week of those.
    static func compare(_ byDay: [Date: Double], today: Date, calendar: Calendar = .current) -> (now: Double, usual: Double)? {
        guard let newest = byDay.keys.max(), let yesterday = calendar.date(byAdding: .day, value: -1, to: today), newest >= yesterday,
              let now = byDay[newest] else { return nil }
        let before = byDay.filter { $0.key < newest }.map(\.value).sorted()
        guard before.count >= 7 else { return nil }
        return (now, before[before.count / 2])
    }
}

extension HealthKitManager {
    static let askedForSleepKey = "healthKitAskedForSleep"
    /// People who connected before sleep and workouts were added haven't been asked about them yet.
    var needsSleepPermission: Bool { !UserDefaults.standard.bool(forKey: Self.askedForSleepKey) }

    func healthDay() async -> HealthDay {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demoHealth") { return .demo }
        #endif
        guard isAuthorized else { return HealthDay() }
        await fetchTodayData()
        let cal = Calendar.current, today = cal.startOfDay(for: .now)
        let week = cal.date(byAdding: .day, value: -7, to: today) ?? today
        let month = cal.date(byAdding: .day, value: -30, to: today) ?? today
        var day = HealthDay(steps: todaySteps, burned: todayActiveEnergy)

        async let sleepSamples = samples(HKCategoryType(.sleepAnalysis), since: week)
        async let workoutSamples = samples(HKObjectType.workoutType(), since: week)
        async let hrv = dailyAverage(.heartRateVariabilitySDNN, .secondUnit(with: .milli), since: month)
        async let resting = dailyAverage(.restingHeartRate, HKUnit.count().unitDivided(by: .minute()), since: month)

        let sleep = await sleepSamples.compactMap { $0 as? HKCategorySample }
        day.nights = HealthDay.nights(from: sleep.compactMap { s in
            let stage: HealthDay.Stretch.Stage
            switch HKCategoryValueSleepAnalysis(rawValue: s.value) {
            case .asleepDeep: stage = .deep
            case .asleepREM: stage = .rem
            case .asleepCore: stage = .core
            case .asleepUnspecified: stage = .other
            default: return nil   // in bed, awake
            }
            return .init(start: s.startDate, end: s.endDate, stage: stage)
        }).suffix(7)
        let workouts = await workoutSamples.compactMap { $0 as? HKWorkout }
        day.workouts = workouts.map { w in
            let (name, icon) = HealthDay.describe(w.workoutActivityType)
            let kcal = w.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0
            return .init(id: w.uuid, name: name, icon: icon, start: w.startDate, minutes: w.duration / 60, kcal: kcal)
        }
        day.hrv = HealthDay.compare(await hrv, today: today)
        day.restingHR = HealthDay.compare(await resting, today: today)
        day.sources = Array(Set((sleep as [HKSample] + workouts).map(\.sourceRevision.source.name))).sorted()
        return day
    }

    /// Newest first.
    private func samples(_ type: HKSampleType, since start: Date) async -> [HKSample] {
        await withCheckedContinuation { done in
            healthStore.execute(HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForSamples(withStart: start, end: nil),
                                              limit: 5000, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]) { _, found, _ in
                done.resume(returning: found ?? [])
            })
        }
    }

    private func dailyAverage(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, since start: Date) async -> [Date: Double] {
        await withCheckedContinuation { done in
            let q = HKStatisticsCollectionQuery(quantityType: HKQuantityType(id), quantitySamplePredicate: HKQuery.predicateForSamples(withStart: start, end: nil),
                                                options: .discreteAverage, anchorDate: start, intervalComponents: DateComponents(day: 1))
            q.initialResultsHandler = { _, all, _ in
                var out: [Date: Double] = [:]
                all?.enumerateStatistics(from: start, to: .now) { s, _ in if let v = s.averageQuantity() { out[s.startDate] = v.doubleValue(for: unit) } }
                done.resume(returning: out)
            }
            healthStore.execute(q)
        }
    }
}

extension HealthDay {
    static func describe(_ type: HKWorkoutActivityType) -> (String, String) {
        switch type {
        case .running: (String(localized: "Run"), "figure.run")
        case .walking: (String(localized: "Walk"), "figure.walk")
        case .hiking: (String(localized: "Hike"), "figure.hiking")
        case .cycling: (String(localized: "Ride"), "figure.outdoor.cycle")
        case .swimming: (String(localized: "Swim"), "figure.pool.swim")
        case .traditionalStrengthTraining, .functionalStrengthTraining: (String(localized: "Strength"), "dumbbell")
        case .yoga, .pilates, .flexibility: (String(localized: "Yoga and stretching"), "figure.yoga")
        case .rowing: (String(localized: "Row"), "figure.rower")
        case .highIntensityIntervalTraining: (String(localized: "Intervals"), "bolt")
        default: (String(localized: "Workout"), "figure.mixed.cardio")
        }
    }

    #if DEBUG
    static var demo: HealthDay {
        let cal = Calendar.current, today = cal.startOfDay(for: .now)
        let hours = [6.9, 7.4, 6.2, 7.8, 7.1, 6.6, 7.6]
        var d = HealthDay(steps: 8_412, burned: 486)
        d.nights = hours.enumerated().map { i, h in
            Night(day: cal.date(byAdding: .day, value: i - 6, to: today)!, asleep: h * 3600, deep: h * 0.16 * 3600, rem: h * 0.23 * 3600, core: h * 0.61 * 3600)
        }
        d.workouts = [.init(id: UUID(), name: "Run", icon: "figure.run", start: today.addingTimeInterval(7 * 3600), minutes: 34, kcal: 352),
                      .init(id: UUID(), name: "Strength", icon: "dumbbell", start: today.addingTimeInterval(-30 * 3600), minutes: 48, kcal: 270)]
        d.hrv = (68, 58); d.restingHR = (52, 55)
        d.sources = ["Apple Watch", "Oura"]
        return d
    }
    #endif
}
