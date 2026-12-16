import Combine
import Foundation

/// Joins Health samples, Pulse sessions, meals and the check-in into the
/// numbers the Health tab shows, recomputed on demand.
@MainActor
final class HealthModel: ObservableObject {
    struct CheckIn: Codable { var day: String; var energy: Int; var soreness: Int }

    let health: HealthStore
    let food: FoodStore
    @Published var body = BodyLog.load()
    var goal: Goal? { Goal.load() }
    var waterTargetMl: Double { max(2000, (food.profile.kg ?? 70) * 35) }

    func logWeight(_ kg: Double) {
        body.days[Meal.dayKey(.now), default: BodyLog.Day()].weightKg = kg
        body.save()
        Task { await HealthWriter.shared.writeWeight(kg) }
    }

    /// Adds or removes water; a removal takes back the most recent Health entry of that size.
    func logWater(ml: Double) {
        let key = Meal.dayKey(.now)
        let current = body.days[key]?.waterMl ?? 0
        let next = max(0, current + ml)
        body.days[key, default: BodyLog.Day()].waterMl = next
        body.save()
        if ml > 0 { Task { await HealthWriter.shared.writeWater(ml) } }
        else if next < current { Task { await HealthWriter.shared.removeWater(current - next) } }
    }
    @Published var checkIn: CheckIn? {
        didSet { if let data = try? JSONEncoder().encode(checkIn) { UserDefaults.standard.set(data, forKey: "companion.checkIn") } }
    }

    init(health: HealthStore, food: FoodStore) {
        self.health = health
        self.food = food
        if let data = UserDefaults.standard.data(forKey: "companion.checkIn"), let saved = try? JSONDecoder().decode(CheckIn.self, from: data),
           saved.day == Meal.dayKey(.now) {
            checkIn = saved
        }
    }

    var sessions: [SessionSummary] { SessionSummary.load() }

    var loads: [Double] {
        TrainingMetrics.dailyLoads(sessions: sessions, workoutMinutes: health.series(.workoutMinutes), days: HealthStore.window)
    }

    var loadSummary: TrainingMetrics.LoadSummary { TrainingMetrics.summarise(loads: loads) }

    var sleep: Scores.Sleep? {
        if let asleep = health.value(.sleepAsleep, on: .now) {
            return Scores.sleep(asleepSeconds: asleep, inBedSeconds: health.value(.sleepInBed, on: .now) ?? asleep,
                                bedtimeMinutes: health.value(.bedtime, on: .now), bedtimeBaseline: health.series(.bedtime),
                                needHours: food.profile.sleepNeedHours)
        }
        if let manual = ManualSleep.load(), manual.day == Meal.dayKey(.now) {
            return Scores.sleep(asleepSeconds: manual.asleepHours * 3600, inBedSeconds: manual.asleepHours * 3600 + 20 * 60,
                                bedtimeMinutes: nil, bedtimeBaseline: [], needHours: food.profile.sleepNeedHours, manual: true)
        }
        return nil
    }

    var yesterdayZone3Minutes: Double {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: .now)!
        return sessions.filter { Calendar.current.isDate($0.endedDate, inSameDayAs: yesterday) }
            .reduce(0) { $0 + (($1.times?.count == 4 ? $1.times![3] : 0) / 60) }
    }

    var gtg: Scores.GTG {
        let loads = self.loads
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: .now)!
        let water = body.water(on: yesterday)
        return Scores.gtg(Scores.GTGInput(
            hrvSeries: health.series(.hrv), restingHRSeries: health.series(.restingHR), sleep: sleep, load: loadSummary,
            yesterdayZone3Minutes: yesterdayZone3Minutes, yesterdayLoad: loads.count >= 2 ? loads[loads.count - 2] : 0,
            checkInEnergy: checkIn?.energy, checkInSoreness: checkIn?.soreness,
            hydrationFraction: water > 0 ? water / waterTargetMl : nil,
            weeklyWeightChange: body.weeklyChangeFraction(), goalKind: goal?.kind.rawValue))
    }
}

struct ManualSleep: Codable {
    var day: String
    var asleepHours: Double
    static let key = "companion.manualSleep"
    static func load() -> ManualSleep? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(ManualSleep.self, from: data)
    }
    func save() { if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: ManualSleep.key) } }
}
