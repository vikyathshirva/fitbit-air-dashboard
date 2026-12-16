import Foundation
import HealthKit

/// Writes finished Pulse sessions to Apple Health as workouts with their
/// heart rate curve. Opt-in; each session is written once.
final class WorkoutWriter {
    static let shared = WorkoutWriter()
    private let store = HKHealthStore()

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "companion.writeSessionsToHealth") }
        set { UserDefaults.standard.set(newValue, forKey: "companion.writeSessionsToHealth") }
    }

    private var written: Set<Double> {
        get { Set(UserDefaults.standard.array(forKey: "companion.writtenSessions") as? [Double] ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "companion.writtenSessions") }
    }

    func authorise() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable(), let heartRate = HKQuantityType.quantityType(forIdentifier: .heartRate),
              let energy = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) else { return false }
        return (try? await store.requestAuthorization(toShare: [HKWorkoutType.workoutType(), heartRate, energy], read: [])) != nil
    }

    /// Writes any session not yet written.
    func sync(_ sessions: [SessionSummary]) async {
        guard WorkoutWriter.enabled, HKHealthStore.isHealthDataAvailable() else { return }
        var done = written
        for session in sessions where !done.contains(session.ended) && (session.tracked ?? 0) >= 60 {
            if await write(session) { done.insert(session.ended) }
        }
        written = done
    }

    private func write(_ session: SessionSummary) async -> Bool {
        let end = session.endedDate
        let start = session.started.map { Date(timeIntervalSince1970: $0 / 1000) } ?? end.addingTimeInterval(-(session.tracked ?? 0))
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = session.mode == "strength" ? .traditionalStrengthTraining : .other
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        do {
            try await builder.beginCollection(at: start)
            var samples: [HKSample] = []
            if let heartRate = HKQuantityType.quantityType(forIdentifier: .heartRate) {
                let unit = HKUnit.count().unitDivided(by: .minute())
                for point in session.series ?? [] {
                    guard let bpm = point.bpm else { continue }
                    let at = start.addingTimeInterval(point.at)
                    guard at <= end else { continue }
                    samples.append(HKQuantitySample(type: heartRate, quantity: HKQuantity(unit: unit, doubleValue: Double(bpm)), start: at, end: at))
                }
            }
            if let kcal = session.kcal, kcal > 0, let energy = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) {
                samples.append(HKQuantitySample(type: energy, quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal), start: start, end: end))
            }
            if !samples.isEmpty { try await builder.addSamples(samples) }
            try await builder.addMetadata([HKMetadataKeyWorkoutBrandName: "Pulse"])
            try await builder.endCollection(at: end)
            return try await builder.finishWorkout() != nil
        } catch {
            return false
        }
    }
}
