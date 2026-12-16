import Foundation
import SwiftData

/// A plan as the model returned it, kept whole, plus the sets logged against it.
@Model
final class PlanRecord {
    @Attribute(.unique) var id: UUID
    var createdAt: Date
    var name: String
    var goal: String
    var json: Data
    var active: Bool
    var sourcePrompt: String

    init(response: PlanResponse, prompt: String) {
        id = UUID()
        createdAt = .now
        name = response.name
        goal = response.goal
        json = (try? JSONEncoder().encode(response)) ?? Data()
        active = true
        sourcePrompt = prompt
    }

    var plan: PlanResponse? { try? JSONDecoder().decode(PlanResponse.self, from: json) }
}

@Model
final class SetLog {
    @Attribute(.unique) var id: UUID
    var loggedAt: Date
    var planId: UUID?
    var exerciseName: String
    var weekIndex: Int
    var weekday: Int
    var setIndex: Int          // Pulse set number when detected, else the order logged
    var reps: Int?
    var weightKg: Double?
    var seconds: Int?
    var peakBPM: Int?
    var toTarget: Int?
    var rest: Int?
    var detected: Bool
    var sessionEnded: Double?

    init(exerciseName: String, planId: UUID?, weekIndex: Int, weekday: Int, setIndex: Int, detected: Bool) {
        id = UUID()
        loggedAt = .now
        self.exerciseName = exerciseName
        self.planId = planId
        self.weekIndex = weekIndex
        self.weekday = weekday
        self.setIndex = setIndex
        self.detected = detected
    }

    var day: String { Meal.dayKey(loggedAt) }
}

/// Today's routine, set logging and per-exercise history.
@MainActor
final class PlanStore: ObservableObject {
    struct Routine {
        var plan: PlanRecord
        var weekIndex: Int
        var day: PlanResponse.Day
        var exercises: [PlanResponse.Exercise] { day.exercises }
    }

    let context: ModelContext
    @Published private(set) var version = 0
    @Published var currentExercise: String?
    @Published var pendingSet: SetLog?

    init(context: ModelContext) {
        self.context = context
    }

    var activePlan: PlanRecord? {
        var descriptor = FetchDescriptor<PlanRecord>(predicate: #Predicate { $0.active }, sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    var plans: [PlanRecord] {
        (try? context.fetch(FetchDescriptor<PlanRecord>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []
    }

    func adopt(_ response: PlanResponse, prompt: String) {
        for plan in plans { plan.active = false }
        context.insert(PlanRecord(response: response, prompt: prompt))
        try? context.save()
        currentExercise = nil
        version += 1
    }

    func remove(_ plan: PlanRecord) {
        context.delete(plan)
        try? context.save()
        version += 1
    }

    /// The day in the plan for a date: the matching weekday in the current week, cycling through the weeks.
    func routine(on date: Date = .now) -> Routine? {
        guard let record = activePlan, let plan = record.plan, !plan.weeks.isEmpty else { return nil }
        let start = Calendar.current.startOfDay(for: record.createdAt)
        let daysSince = max(0, Calendar.current.dateComponents([.day], from: start, to: date).day ?? 0)
        let weekIndex = (daysSince / 7) % plan.weeks.count
        let weekday = Calendar.current.component(.weekday, from: date)   // 1 Sunday … 7 Saturday
        let isoWeekday = weekday == 1 ? 7 : weekday - 1                   // plan uses 1 Monday … 7 Sunday
        guard let day = plan.weeks[weekIndex].days.first(where: { $0.weekday == isoWeekday }) else { return nil }
        return Routine(plan: record, weekIndex: weekIndex, day: day)
    }

    /// Next planned day after today, for the rest-day message.
    func nextDay(after date: Date = .now) -> (PlanResponse.Day, Date)? {
        for offset in 1...7 {
            let next = Calendar.current.date(byAdding: .day, value: offset, to: date)!
            if let routine = routine(on: next) { return (routine.day, next) }
        }
        return nil
    }

    func logs(on date: Date = .now) -> [SetLog] {
        let key = Meal.dayKey(date)
        let all = (try? context.fetch(FetchDescriptor<SetLog>(sortBy: [SortDescriptor(\.loggedAt)]))) ?? []
        return all.filter { $0.day == key }
    }

    func logs(forExercise name: String) -> [SetLog] {
        let all = (try? context.fetch(FetchDescriptor<SetLog>(sortBy: [SortDescriptor(\.loggedAt, order: .reverse)]))) ?? []
        return all.filter { $0.exerciseName.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// The exercise a new set belongs to: the chosen one, else the first with sets left today.
    func targetExercise(routine: Routine?) -> String? {
        if let currentExercise { return currentExercise }
        guard let routine else { return nil }
        let today = logs()
        return routine.exercises.first { exercise in today.filter { $0.exerciseName == exercise.name }.count < exercise.sets.count }?.name
            ?? routine.exercises.last?.name
    }

    @discardableResult
    func logSet(exercise: String, reps: Int?, weightKg: Double?, seconds: Int? = nil, detected: Bool = false, setIndex: Int? = nil,
                peakBPM: Int? = nil, routine: Routine?) -> SetLog {
        let count = logs().filter { $0.exerciseName == exercise }.count
        let log = SetLog(exerciseName: exercise, planId: routine?.plan.id, weekIndex: routine?.weekIndex ?? 0,
                         weekday: routine?.day.weekday ?? 0, setIndex: setIndex ?? count + 1, detected: detected)
        log.reps = reps
        log.weightKg = weightKg
        log.seconds = seconds
        log.peakBPM = peakBPM
        context.insert(log)
        try? context.save()
        version += 1
        return log
    }

    func update(_ log: SetLog) {
        try? context.save()
        version += 1
    }

    func delete(_ log: SetLog) {
        context.delete(log)
        try? context.save()
        version += 1
    }

    /// A detected set from the monitor: attach to the current exercise and offer reps/weight entry.
    func detectedSetEnded(index: Int, peak: Int?, duration: Int?, routine: Routine?) {
        guard let exercise = targetExercise(routine: routine) else { return }
        let log = logSet(exercise: exercise, reps: nil, weightKg: nil, seconds: duration, detected: true, setIndex: index, peakBPM: peak, routine: routine)
        pendingSet = log
    }

    func detectedRestReady(toTarget: Int) {
        guard let last = logs().last, last.detected, last.toTarget == nil else { return }
        last.toTarget = toTarget
        update(last)
    }

    /// Per session: sets, volume, peak heart rate and average rest to ready.
    struct Performance: Identifiable {
        var day: String
        var sets: Int
        var volume: Double
        var peakBPM: Int?
        var meanToTarget: Double?
        var id: String { day }
    }

    func performance(forExercise name: String) -> [Performance] {
        let grouped = Dictionary(grouping: logs(forExercise: name), by: \.day)
        return grouped.map { day, logs in
            let targets = logs.compactMap(\.toTarget)
            return Performance(day: day, sets: logs.count,
                               volume: logs.reduce(0) { $0 + Double($1.reps ?? 0) * ($1.weightKg ?? 0) },
                               peakBPM: logs.compactMap(\.peakBPM).max(),
                               meanToTarget: targets.isEmpty ? nil : Double(targets.reduce(0, +)) / Double(targets.count))
        }
        .sorted { $0.day < $1.day }
    }

    /// Sets done versus prescribed, peak heart rate and rest to ready per exercise, last 7 days.
    func weekPerformance() -> [[String: Any]] {
        let since = Calendar.current.date(byAdding: .day, value: -7, to: .now)!
        let all = ((try? context.fetch(FetchDescriptor<SetLog>())) ?? []).filter { $0.loggedAt >= since }
        let prescribed: [String: Int] = (activePlan?.plan?.weeks.flatMap { $0.days }.flatMap { $0.exercises } ?? []).reduce(into: [:]) { $0[$1.name] = $1.sets.count }
        return Dictionary(grouping: all, by: \.exerciseName).map { name, logs in
            var entry: [String: Any] = ["exercise": name, "sets_done": logs.count, "sets_prescribed": prescribed[name] ?? 0]
            let volume = logs.reduce(0) { $0 + Double($1.reps ?? 0) * ($1.weightKg ?? 0) }
            if volume > 0 { entry["volume_kg"] = Int(volume.rounded()) }
            if let peak = logs.compactMap(\.peakBPM).max() { entry["peak_bpm"] = peak }
            let targets = logs.compactMap(\.toTarget)
            if !targets.isEmpty { entry["mean_rest_to_ready_s"] = targets.reduce(0, +) / targets.count }
            return entry
        }
    }

    func seedDemo() {
        guard plans.isEmpty, let example = Contracts.example("plan", as: PlanResponse.self) else { return }
        adopt(example, prompt: "Demo plan")
    }
}
