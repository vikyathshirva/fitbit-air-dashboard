import Combine
import Foundation
import HealthKit

/// Today's vitals from the watch's own Health store: HRV, resting heart
/// rate, steps and last night's sleep.
final class WatchVitals: ObservableObject {
    @Published private(set) var hrv: Double?
    @Published private(set) var restingHR: Double?
    @Published private(set) var steps: Double?
    @Published private(set) var sleepHours: Double?
    @Published private(set) var updated: Date?
    @Published private(set) var hrvWeek: [Double?] = []
    @Published private(set) var restingWeek: [Double?] = []
    @Published private(set) var stepsWeek: [Double?] = []

    private let store = HKHealthStore()
    private var authorised = false

    private var types: Set<HKObjectType> {
        var set = Set<HKObjectType>()
        for id in [HKQuantityTypeIdentifier.heartRateVariabilitySDNN, .restingHeartRate, .stepCount] {
            if let type = HKQuantityType.quantityType(forIdentifier: id) { set.insert(type) }
        }
        if let sleep = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) { set.insert(sleep) }
        return set
    }

    func refresh() {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        if authorised { query(); return }
        store.requestAuthorization(toShare: [], read: types) { [weak self] _, _ in
            self?.authorised = true
            self?.query()
        }
    }

    private func query() {
        let start = Calendar.current.startOfDay(for: .now)
        average(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), since: start.addingTimeInterval(-36 * 3600)) { [weak self] value in
            DispatchQueue.main.async { self?.hrv = value }
        }
        average(.restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute()), since: start.addingTimeInterval(-36 * 3600)) { [weak self] value in
            DispatchQueue.main.async { self?.restingHR = value }
        }
        sum(.stepCount, unit: .count(), since: start) { [weak self] value in
            DispatchQueue.main.async { self?.steps = value; self?.updated = .now }
        }
        sleep(since: start.addingTimeInterval(-18 * 3600)) { [weak self] hours in
            DispatchQueue.main.async { self?.sleepHours = hours }
        }
        let weekStart = Calendar.current.date(byAdding: .day, value: -6, to: start)!
        daily(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), cumulative: false, from: weekStart) { [weak self] list in DispatchQueue.main.async { self?.hrvWeek = list } }
        daily(.restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute()), cumulative: false, from: weekStart) { [weak self] list in DispatchQueue.main.async { self?.restingWeek = list } }
        daily(.stepCount, unit: .count(), cumulative: true, from: weekStart) { [weak self] list in DispatchQueue.main.async { self?.stepsWeek = list } }
    }

    /// One value per day for the last seven days, oldest first.
    private func daily(_ id: HKQuantityTypeIdentifier, unit: HKUnit, cumulative: Bool, from start: Date, completion: @escaping ([Double?]) -> Void) {
        guard let type = HKQuantityType.quantityType(forIdentifier: id) else { return completion([]) }
        let query = HKStatisticsCollectionQuery(quantityType: type, quantitySamplePredicate: HKQuery.predicateForSamples(withStart: start, end: nil),
                                                options: cumulative ? .cumulativeSum : .discreteAverage, anchorDate: start, intervalComponents: DateComponents(day: 1))
        query.initialResultsHandler = { _, collection, _ in
            var list: [Double?] = []
            collection?.enumerateStatistics(from: start, to: .now) { statistics, _ in
                list.append(cumulative ? statistics.sumQuantity()?.doubleValue(for: unit) : statistics.averageQuantity()?.doubleValue(for: unit))
            }
            completion(list)
        }
        store.execute(query)
    }

    private func average(_ id: HKQuantityTypeIdentifier, unit: HKUnit, since: Date, completion: @escaping (Double?) -> Void) {
        guard let type = HKQuantityType.quantityType(forIdentifier: id) else { return completion(nil) }
        let query = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: HKQuery.predicateForSamples(withStart: since, end: nil), options: .discreteAverage) { _, result, _ in
            completion(result?.averageQuantity()?.doubleValue(for: unit))
        }
        store.execute(query)
    }

    private func sum(_ id: HKQuantityTypeIdentifier, unit: HKUnit, since: Date, completion: @escaping (Double?) -> Void) {
        guard let type = HKQuantityType.quantityType(forIdentifier: id) else { return completion(nil) }
        let query = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: HKQuery.predicateForSamples(withStart: since, end: nil), options: .cumulativeSum) { _, result, _ in
            completion(result?.sumQuantity()?.doubleValue(for: unit))
        }
        store.execute(query)
    }

    private func sleep(since: Date, completion: @escaping (Double?) -> Void) {
        guard let type = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) else { return completion(nil) }
        let query = HKSampleQuery(sampleType: type, predicate: HKQuery.predicateForSamples(withStart: since, end: nil), limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
            var seconds = 0.0
            for sample in samples as? [HKCategorySample] ?? [] {
                switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
                case .asleepUnspecified, .asleepCore, .asleepDeep, .asleepREM: seconds += sample.endDate.timeIntervalSince(sample.startDate)
                default: break
                }
            }
            completion(seconds > 0 ? seconds / 3600 : nil)
        }
        store.execute(query)
    }
}
