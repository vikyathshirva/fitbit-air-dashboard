import Combine
import Foundation
import HealthKit

/// Daily values per metric for the last 28 days, read from HealthKit and
/// cached so the screens never wait on a query. Each metric remembers
/// whether this phone has ever had data for it.
@MainActor
final class HealthStore: ObservableObject {
    enum Metric: String, CaseIterable, Codable {
        case steps, distance, hrv, restingHR, sleepAsleep, sleepInBed, bedtime, activeEnergy, workoutMinutes
        case spo2, respiratoryRate, bodyTemperature, vo2Max

        var title: String {
            switch self {
            case .steps: return "Steps"
            case .distance: return "Distance"
            case .hrv: return "HRV (SDNN)"
            case .restingHR: return "Resting heart rate"
            case .sleepAsleep: return "Sleep"
            case .sleepInBed: return "Time in bed"
            case .bedtime: return "Bedtime"
            case .activeEnergy: return "Active energy"
            case .workoutMinutes: return "Workouts"
            case .spo2: return "Blood oxygen"
            case .respiratoryRate: return "Respiratory rate"
            case .bodyTemperature: return "Body temperature"
            case .vo2Max: return "Cardio fitness"
            }
        }
    }

    struct Cache: Codable {
        var days: [String: [Metric: Double]] = [:]      // day key → metric → value
        var sources: [Metric: String] = [:]
        var fetchedAt: Date?
        var authorised = false
    }

    static let cacheKey = "companion.healthCache"
    static let window = 28          // baseline window
    static let archive = 366        // days kept for the trend screens

    @Published private(set) var cache = Cache()
    @Published private(set) var refreshing = false
    /// Bundle identifier of the only app whose samples are read; nil reads every source.
    @Published var sourceFilter: String? = UserDefaults.standard.string(forKey: "companion.healthSource") {
        didSet { UserDefaults.standard.set(sourceFilter, forKey: "companion.healthSource") }
    }
    @Published private(set) var knownSources: [(name: String, bundle: String)] = []
    private let store = HKHealthStore()

    var available: Bool { HKHealthStore.isHealthDataAvailable() }

    init() {
        if let data = UserDefaults.standard.data(forKey: HealthStore.cacheKey), let saved = try? JSONDecoder().decode(Cache.self, from: data) {
            cache = saved
        }
    }

    static func dayKey(_ date: Date) -> String { Meal.dayKey(date) }

    func value(_ metric: Metric, on date: Date) -> Double? { cache.days[HealthStore.dayKey(date)]?[metric] }

    /// Oldest first, one entry per day over the window; nil where there is no sample.
    func series(_ metric: Metric, days: Int = window) -> [Double?] {
        (0..<days).reversed().map { offset in
            value(metric, on: Calendar.current.date(byAdding: .day, value: -offset, to: .now)!)
        }
    }

    func hasData(_ metric: Metric) -> Bool { cache.sources[metric] != nil }

    var stepsToday: Double? { value(.steps, on: .now) }

    private var readTypes: Set<HKObjectType> {
        var set = Set<HKObjectType>()
        for id in [HKQuantityTypeIdentifier.stepCount, .distanceWalkingRunning, .heartRateVariabilitySDNN, .restingHeartRate, .activeEnergyBurned, .heartRate,
                   .oxygenSaturation, .respiratoryRate, .bodyTemperature, .vo2Max] {
            if let type = HKQuantityType.quantityType(forIdentifier: id) { set.insert(type) }
        }
        if let sleep = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) { set.insert(sleep) }
        set.insert(HKWorkoutType.workoutType())
        return set
    }

    func authorise() async {
        guard available else { return }
        _ = try? await store.requestAuthorization(toShare: [], read: readTypes)
        cache.authorised = true
        await refresh()
    }

    func refresh(force: Bool = false) async {
        guard available, cache.authorised, !refreshing else { return }
        if !force, let fetched = cache.fetchedAt, Date().timeIntervalSince(fetched) < 60 { return }
        refreshing = true
        defer { refreshing = false }
        var days: [String: [Metric: Double]] = [:]
        var sources: [Metric: String] = [:]
        let start = Calendar.current.startOfDay(for: Calendar.current.date(byAdding: .day, value: -(HealthStore.archive - 1), to: .now)!)
        for (metric, id, unit) in [(Metric.steps, HKQuantityTypeIdentifier.stepCount, HKUnit.count()),
                                   (.distance, .distanceWalkingRunning, .meter()),
                                   (.activeEnergy, .activeEnergyBurned, .kilocalorie())] {
            let result = await cumulative(id, unit: unit, from: start)
            for (day, value) in result.values { days[day, default: [:]][metric] = value }
            if let source = result.source { sources[metric] = source }
        }
        for (metric, id, unit) in [(Metric.hrv, HKQuantityTypeIdentifier.heartRateVariabilitySDNN, HKUnit.secondUnit(with: .milli)),
                                   (.restingHR, .restingHeartRate, HKUnit.count().unitDivided(by: .minute())),
                                   (.spo2, .oxygenSaturation, HKUnit.percent()),
                                   (.respiratoryRate, .respiratoryRate, HKUnit.count().unitDivided(by: .minute())),
                                   (.bodyTemperature, .bodyTemperature, HKUnit.degreeCelsius()),
                                   (.vo2Max, .vo2Max, HKUnit(from: "ml/kg*min"))] {
            let result = await dailyAverage(id, unit: unit, from: start)
            for (day, value) in result.values { days[day, default: [:]][metric] = value }
            if let source = result.source { sources[metric] = source }
        }
        let sleep = await sleepNights(from: start)
        for (day, night) in sleep.values {
            days[day, default: [:]][.sleepAsleep] = night.asleep
            days[day, default: [:]][.sleepInBed] = night.inBed
            if let bedtime = night.bedtime { days[day, default: [:]][.bedtime] = bedtime }
        }
        if let source = sleep.source { sources[.sleepAsleep] = source; sources[.sleepInBed] = source; sources[.bedtime] = source }
        let workouts = await workoutMinutes(from: start)
        for (day, value) in workouts.values { days[day, default: [:]][.workoutMinutes] = value }
        if let source = workouts.source { sources[.workoutMinutes] = source }
        // Drop days outside the window.
        let keep = Set((0..<HealthStore.archive).map { HealthStore.dayKey(Calendar.current.date(byAdding: .day, value: -$0, to: .now)!) })
        days = days.filter { keep.contains($0.key) }
        cache = Cache(days: days, sources: sources, fetchedAt: Date(), authorised: true)
        if let data = try? JSONEncoder().encode(cache) { UserDefaults.standard.set(data, forKey: HealthStore.cacheKey) }
    }

    private struct DailyResult { var values: [String: Double] = [:]; var source: String? }

    /// Apps that have written any of the read types, for the source picker.
    func loadSources() async {
        var found: [String: String] = [:]
        for type in readTypes.compactMap({ $0 as? HKSampleType }) {
            let sources: Set<HKSource> = await withCheckedContinuation { continuation in
                let query = HKSourceQuery(sampleType: type, samplePredicate: nil) { _, sources, _ in continuation.resume(returning: sources ?? []) }
                store.execute(query)
            }
            for source in sources where source.bundleIdentifier != Bundle.main.bundleIdentifier { found[source.bundleIdentifier] = source.name }
        }
        knownSources = found.map { (name: $0.value, bundle: $0.key) }.sorted { $0.name < $1.name }
    }

    /// Samples since `start`, restricted to the chosen source when one is set.
    private func predicate(for type: HKSampleType, from start: Date) async -> NSPredicate {
        let dates = HKQuery.predicateForSamples(withStart: start, end: nil)
        guard let sourceFilter else { return dates }
        let sources: Set<HKSource> = await withCheckedContinuation { continuation in
            let query = HKSourceQuery(sampleType: type, samplePredicate: nil) { _, sources, _ in continuation.resume(returning: sources ?? []) }
            store.execute(query)
        }
        let chosen = sources.filter { $0.bundleIdentifier == sourceFilter }
        guard !chosen.isEmpty else { return NSPredicate(value: false) }
        return NSCompoundPredicate(andPredicateWithSubpredicates: [dates, HKQuery.predicateForObjects(from: chosen)])
    }

    private func cumulative(_ id: HKQuantityTypeIdentifier, unit: HKUnit, from start: Date) async -> DailyResult {
        guard let type = HKQuantityType.quantityType(forIdentifier: id) else { return DailyResult() }
        let predicate = await predicate(for: type, from: start)
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsCollectionQuery(quantityType: type, quantitySamplePredicate: predicate,
                                                    options: .cumulativeSum, anchorDate: start, intervalComponents: DateComponents(day: 1))
            query.initialResultsHandler = { _, collection, _ in
                var result = DailyResult()
                collection?.enumerateStatistics(from: start, to: .now) { statistics, _ in
                    if let sum = statistics.sumQuantity()?.doubleValue(for: unit), sum > 0 {
                        result.values[HealthStore.dayKey(statistics.startDate)] = sum
                        result.source = result.source ?? (statistics.sources?.first?.name ?? "Apple Health")
                    }
                }
                continuation.resume(returning: result)
            }
            store.execute(query)
        }
    }

    private func dailyAverage(_ id: HKQuantityTypeIdentifier, unit: HKUnit, from start: Date) async -> DailyResult {
        guard let type = HKQuantityType.quantityType(forIdentifier: id) else { return DailyResult() }
        let predicate = await predicate(for: type, from: start)
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsCollectionQuery(quantityType: type, quantitySamplePredicate: predicate,
                                                    options: .discreteAverage, anchorDate: start, intervalComponents: DateComponents(day: 1))
            query.initialResultsHandler = { _, collection, _ in
                var result = DailyResult()
                collection?.enumerateStatistics(from: start, to: .now) { statistics, _ in
                    if let average = statistics.averageQuantity()?.doubleValue(for: unit) {
                        result.values[HealthStore.dayKey(statistics.startDate)] = average
                        result.source = result.source ?? (statistics.sources?.first?.name ?? "Apple Health")
                    }
                }
                continuation.resume(returning: result)
            }
            store.execute(query)
        }
    }

    private struct Night { var asleep = 0.0; var inBed = 0.0; var bedtime: Double? }
    private struct NightResult { var values: [String: Night] = [:]; var source: String? }

    /// Sleep samples grouped into the night that ends on each day (noon to noon).
    private func sleepNights(from start: Date) async -> NightResult {
        guard let type = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) else { return NightResult() }
        let predicate = await predicate(for: type, from: start.addingTimeInterval(-12 * 3600))
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate,
                                      limit: HKObjectQueryNoLimit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { _, samples, _ in
                var result = NightResult()
                for sample in samples as? [HKCategorySample] ?? [] {
                    let endDay = Calendar.current.startOfDay(for: sample.endDate.addingTimeInterval(12 * 3600))
                    let key = HealthStore.dayKey(endDay)
                    var night = result.values[key] ?? Night()
                    let seconds = sample.endDate.timeIntervalSince(sample.startDate)
                    switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
                    case .inBed:
                        night.inBed += seconds
                    case .asleepUnspecified, .asleepCore, .asleepDeep, .asleepREM:
                        night.asleep += seconds
                        if night.bedtime == nil {
                            let components = Calendar.current.dateComponents([.hour, .minute], from: sample.startDate)
                            var minutes = Double(components.hour! * 60 + components.minute!)
                            if minutes < 12 * 60 { minutes += 24 * 60 }   // after midnight counts as late evening
                            night.bedtime = minutes
                        }
                    default:
                        break
                    }
                    result.values[key] = night
                    result.source = result.source ?? sample.sourceRevision.source.name
                }
                for (key, night) in result.values where night.inBed < night.asleep { result.values[key]?.inBed = night.asleep }
                continuation.resume(returning: result)
            }
            store.execute(query)
        }
    }

    private func workoutMinutes(from start: Date) async -> DailyResult {
        let predicate = await predicate(for: HKWorkoutType.workoutType(), from: start)
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: HKWorkoutType.workoutType(), predicate: predicate,
                                      limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                var result = DailyResult()
                for workout in samples as? [HKWorkout] ?? [] where workout.sourceRevision.source.bundleIdentifier != Bundle.main.bundleIdentifier {
                    result.values[HealthStore.dayKey(workout.startDate), default: 0] += workout.duration / 60
                    result.source = result.source ?? workout.sourceRevision.source.name
                }
                continuation.resume(returning: result)
            }
            store.execute(query)
        }
    }

    /// Simulator demo: a plausible month of data.
    func seedDemo() {
        var days: [String: [Metric: Double]] = [:]
        for offset in 0..<HealthStore.archive {
            let date = Calendar.current.date(byAdding: .day, value: -offset, to: .now)!
            let wobble = sin(Double(offset) / 3) + 0.4 * sin(Double(offset) / 40)
            days[HealthStore.dayKey(date)] = [
                .steps: 6500 + 2500 * wobble + Double(offset % 5) * 300,
                .distance: 4800 + 1800 * wobble,
                .hrv: 48 + 9 * wobble - (offset < 2 ? 12 : 0),
                .restingHR: 56 - 2 * wobble + (offset < 2 ? 5 : 0),
                .sleepAsleep: (6.6 + 0.9 * wobble) * 3600,
                .sleepInBed: (7.4 + 0.9 * wobble) * 3600,
                .bedtime: 23 * 60 + 15 + 25 * wobble,
                .activeEnergy: 380 + 160 * wobble,
            ]
        }
        cache = Cache(days: days, sources: [.steps: "iPhone", .distance: "iPhone", .hrv: "Apple Watch", .restingHR: "Apple Watch",
                                             .sleepAsleep: "Apple Watch", .sleepInBed: "Apple Watch", .bedtime: "Apple Watch", .activeEnergy: "Apple Watch"],
                      fetchedAt: Date(), authorised: true)
    }
}
