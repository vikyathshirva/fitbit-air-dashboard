import Foundation
import HealthKit

/// Writes meals to Apple Health as dietary samples and removes them when a
/// meal is deleted. Opt-in; authorisation is asked on first use.
final class HealthWriter {
    static let shared = HealthWriter()
    private let store = HKHealthStore()

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "companion.writeMealsToHealth") }
        set { UserDefaults.standard.set(newValue, forKey: "companion.writeMealsToHealth") }
    }

    private var types: [(HKQuantityTypeIdentifier, HKUnit, (Meal) -> Double?)] {
        [(.dietaryEnergyConsumed, .kilocalorie(), { $0.kcal }),
         (.dietaryProtein, .gram(), { $0.protein }),
         (.dietaryCarbohydrates, .gram(), { $0.carbs }),
         (.dietaryFatTotal, .gram(), { $0.fat }),
         (.dietaryFiber, .gram(), { meal in meal.items.compactMap(\.fibre).isEmpty ? nil : meal.items.reduce(0) { $0 + ($1.fibre ?? 0) } }),
         (.dietarySugar, .gram(), { meal in meal.items.compactMap(\.sugar).isEmpty ? nil : meal.items.reduce(0) { $0 + ($1.sugar ?? 0) } }),
         (.dietarySodium, .gramUnit(with: .milli), { meal in meal.items.compactMap(\.sodium).isEmpty ? nil : meal.items.reduce(0) { $0 + ($1.sodium ?? 0) } })]
    }

    func writeWeight(_ kg: Double) async {
        guard HealthWriter.enabled, let type = HKQuantityType.quantityType(forIdentifier: .bodyMass) else { return }
        let sample = HKQuantitySample(type: type, quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: kg), start: .now, end: .now)
        _ = try? await store.save(sample)
    }

    func writeWater(_ ml: Double) async {
        guard HealthWriter.enabled, let type = HKQuantityType.quantityType(forIdentifier: .dietaryWater) else { return }
        let sample = HKQuantitySample(type: type, quantity: HKQuantity(unit: .literUnit(with: .milli), doubleValue: ml), start: .now, end: .now)
        _ = try? await store.save(sample)
    }

    /// Deletes today's most recent water entries from Pulse adding up to the amount removed.
    func removeWater(_ ml: Double) async {
        guard HealthWriter.enabled, let type = HKQuantityType.quantityType(forIdentifier: .dietaryWater) else { return }
        let start = Calendar.current.startOfDay(for: .now)
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [HKQuery.predicateForSamples(withStart: start, end: nil), HKQuery.predicateForObjects(from: HKSource.default())])
        let samples: [HKQuantitySample] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: 50, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { _, results, _ in
                continuation.resume(returning: results as? [HKQuantitySample] ?? [])
            }
            store.execute(query)
        }
        var remaining = ml
        var toDelete: [HKQuantitySample] = []
        for sample in samples where remaining > 0 {
            toDelete.append(sample)
            remaining -= sample.quantity.doubleValue(for: .literUnit(with: .milli))
        }
        if !toDelete.isEmpty { _ = try? await store.delete(toDelete) }
    }

    func authorise() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        var share = Set(types.compactMap { HKQuantityType.quantityType(forIdentifier: $0.0) })
        if let mass = HKQuantityType.quantityType(forIdentifier: .bodyMass) { share.insert(mass) }
        if let water = HKQuantityType.quantityType(forIdentifier: .dietaryWater) { share.insert(water) }
        return (try? await store.requestAuthorization(toShare: share, read: [])) != nil
    }

    /// Returns the UUIDs of the samples written.
    func write(_ meal: Meal) async -> [String] {
        guard HealthWriter.enabled, HKHealthStore.isHealthDataAvailable() else { return [] }
        var samples: [HKQuantitySample] = []
        for (identifier, unit, value) in types {
            guard let type = HKQuantityType.quantityType(forIdentifier: identifier), let amount = value(meal), amount > 0 else { continue }
            samples.append(HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: amount), start: meal.loggedAt, end: meal.loggedAt,
                                            metadata: [HKMetadataKeyFoodType: meal.items.map(\.name).joined(separator: ", ")]))
        }
        guard !samples.isEmpty, (try? await store.save(samples)) != nil else { return [] }
        return samples.map { $0.uuid.uuidString }
    }

    func remove(sampleIds: [String]) async {
        let ids = sampleIds.compactMap(UUID.init)
        guard !ids.isEmpty else { return }
        for (identifier, _, _) in types {
            guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { continue }
            let predicate = HKQuery.predicateForObjects(with: Set(ids))
            _ = try? await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int, Error>) in
                store.deleteObjects(of: type, predicate: predicate) { _, count, error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: count) }
                }
            }
        }
    }
}
