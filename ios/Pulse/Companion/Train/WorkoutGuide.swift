import Combine
import Foundation
import UIKit
import UserNotifications

/// Runs a Sets-mode session against today's routine: says which exercise and
/// set is next, watches heart rate during the set, asks for reps and weight
/// when a set ends, times the rest, nudges when ready, and stops you when
/// you're overloaded. All rules run on the phone; the coach reviews at the end.
@MainActor
final class WorkoutGuide: ObservableObject {
    enum Phase: Equatable { case idle, ready, working, resting, done }

    struct Live {
        var bpm: Int?
        var restState: String?
        var restSet = 0
        var restTarget: Int?
        var restElapsed: Int?
        var restPeak: Int?
        var maximum: Int?
    }

    @Published private(set) var active = false
    @Published private(set) var phase = Phase.idle
    @Published private(set) var exerciseIndex = 0
    @Published private(set) var live = Live()
    @Published private(set) var message = ""
    @Published private(set) var warning: String?
    @Published private(set) var pendingSet: SetLog?
    @Published private(set) var startedAt: Date?
    @Published var dismissed = false

    private let plans: PlanStore
    private let profile: () -> ProfileExtra
    private var routine: PlanStore.Routine?
    private var highSince: Date?
    private var cappedRests = 0
    private var lastRestState: String?
    private var observers: [Any] = []
    private let haptics = UINotificationFeedbackGenerator()

    init(plans: PlanStore, profile: @escaping () -> ProfileExtra) {
        self.plans = plans
        self.profile = profile
        observers.append(NotificationCenter.default.addObserver(forName: .companionLive, object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in self?.receive(note.userInfo ?? [:]) }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .companionSetEnded, object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in self?.setEnded(note.userInfo ?? [:]) }
        })
    }

    var exercises: [PlanResponse.Exercise] { routine?.exercises ?? [] }
    var exercise: PlanResponse.Exercise? { exerciseIndex < exercises.count ? exercises[exerciseIndex] : nil }
    var setsDone: Int { exercise.map { name in plans.logs().filter { $0.exerciseName == name.name }.count } ?? 0 }
    var setsPrescribed: Int { exercise?.sets.count ?? 0 }
    var nextPrescription: PlanResponse.SetSpec? {
        guard let exercise else { return nil }
        return exercise.sets[min(setsDone, exercise.sets.count - 1)]
    }
    var maxHR: Int { live.maximum ?? (220 - (profile().age ?? 35)) }

    /// Rest the plan asks for on this set, else the adaptive timer's own target.
    var restAdvice: String {
        if let rest = nextPrescription?.rest_s { return "Plan says rest \(rest) s" }
        return "Rest until the ring turns green"
    }

    @Published private(set) var needsDay = false

    private func receive(_ info: [AnyHashable: Any]) {
        let connected = info["connected"] as? Bool ?? false
        let strength = info["strength"] as? Bool ?? false
        live = Live(bpm: info["bpm"] as? Int, restState: info["restState"] as? String, restSet: info["restSet"] as? Int ?? 0,
                    restTarget: info["restTarget"] as? Int, restElapsed: info["restElapsed"] as? Int, restPeak: info["restPeak"] as? Int,
                    maximum: info["maximum"] as? Int)
        if connected && strength && !active {
            begin()
        } else if (!connected || !strength) && active {
            finish()
        }
        guard active else { return }
        updatePhase()
        watchOverload()
        if phase == .resting { WatchContext.shared.updateGuideThrottled(watchState()) }
    }

    private func begin() {
        routine = plans.routine()
        active = true
        dismissed = false
        startedAt = .now
        cappedRests = 0
        phase = .ready
        if routine != nil {
            needsDay = false
            exerciseIndex = firstIncompleteExercise()
            plans.currentExercise = exercise?.name
            message = exercise.map { "First up: \($0.name). \(describe($0)). Start when you're set." } ?? "Sets will be logged as you go."
            pushWatch(nudge: ("start", message))
        } else {
            needsDay = plans.activePlan?.plan != nil
            message = needsDay ? "No planned day today. Pick a day from the plan, or train free and I'll log the sets."
                               : "No plan yet. Sets are logged as free sets; create a plan in Train to get cues."
            plans.currentExercise = nil
        }
        requestNotifications()
    }

    /// Days of the active plan, for a day without a routine.
    var planDays: [(label: String, day: PlanResponse.Day, week: Int)] {
        guard let plan = plans.activePlan?.plan else { return [] }
        let names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        return plan.weeks.enumerated().flatMap { weekIndex, week in
            week.days.map { (label: (plan.weeks.count > 1 ? "W\(weekIndex + 1) " : "") + names[max(0, min(6, $0.weekday - 1))] + " · " + $0.focus, day: $0, week: weekIndex) }
        }
    }

    func useDay(_ day: PlanResponse.Day, week: Int) {
        guard let record = plans.activePlan else { return }
        routine = PlanStore.Routine(plan: record, weekIndex: week, day: day)
        needsDay = false
        exerciseIndex = firstIncompleteExercise()
        plans.currentExercise = exercise?.name
        message = exercise.map { "Doing \(day.focus). First up: \($0.name). \(describe($0))." } ?? "Sets will be logged as you go."
    }

    func trainFree() {
        needsDay = false
        message = "Free session: sets are logged under Free sets with their peak heart rate."
    }

    private func finish() {
        guard active else { return }
        active = false
        phase = .done
        message = "Workout finished. " + summaryLine()
        WatchContext.shared.updateGuide(nil)
    }

    func end() {
        finish()
        dismissed = true
    }

    private func firstIncompleteExercise() -> Int {
        let today = plans.logs()
        return exercises.firstIndex { exercise in today.filter { $0.exerciseName == exercise.name }.count < exercise.sets.count } ?? max(0, exercises.count - 1)
    }

    private func updatePhase() {
        let state = live.restState
        defer { lastRestState = state }
        switch state {
        case "working":
            if phase != .working {
                phase = .working
                message = exercise.map { "Set \(setsDone + 1) of \($0.sets.count): \($0.name)" + (nextPrescription.map { " · \($0.label)" + ($0.load.map { " · \($0)" } ?? "") } ?? "") } ?? "Set running"
                warning = nil
                pushWatch()
            }
        case "resting":
            if phase != .resting, lastRestState == "working" || pendingSet != nil {
                phase = .resting
                let seconds = nextPrescription?.rest_s
                message = "Rest. " + (seconds.map { "Plan says \($0) s; " } ?? "") + "the ring turns green when your heart rate is back."
                pushWatch()
            }
        case "ready":
            if phase != .ready {
                phase = .ready
                cappedRests = (live.restElapsed ?? 0) >= 150 && (live.bpm ?? 0) > (live.restTarget ?? 999) ? cappedRests + 1 : 0
                advanceIfExerciseDone()
                if let exercise {
                    message = "Ready. Set \(setsDone + 1) of \(exercise.sets.count): \(exercise.name)" + (nextPrescription.map { ", \($0.label)" + ($0.load.map { " at \($0)" } ?? "") } ?? "") + ". Go."
                    notify("Ready for set \(setsDone + 1) of \(exercise.sets.count)", exercise.name + (nextPrescription.map { " · \($0.label)" } ?? ""))
                }
                if cappedRests >= 2 {
                    warning = "Two rests hit the cap without your heart rate coming back. Take another minute, or drop the last set of this exercise."
                }
                pushWatch(nudge: ("ready", message))
            }
        default:
            break
        }
    }

    private func advanceIfExerciseDone() {
        guard let exercise, setsDone >= exercise.sets.count else { return }
        if exerciseIndex + 1 < exercises.count {
            exerciseIndex += 1
            plans.currentExercise = self.exercise?.name
            cappedRests = 0
            if let next = self.exercise { message = "\(exercise.name) done. Next: \(next.name). \(describe(next))." }
        } else {
            message = "That's the plan for today. " + summaryLine()
            phase = .done
        }
    }

    private func setEnded(_ info: [AnyHashable: Any]) {
        guard active else { return }
        // PlanStore has already logged the set; take over its reps/weight prompt.
        if let logged = plans.pendingSet {
            pendingSet = logged
        } else if exercise == nil {
            pendingSet = plans.logSet(exercise: "Free sets", reps: nil, weightKg: nil, seconds: info["duration"] as? Int, detected: true,
                                      setIndex: info["index"] as? Int, peakBPM: info["peak"] as? Int, routine: routine)
        }
        plans.pendingSet = nil
        let peak = info["peak"] as? Int
        var text = "Set \(setsDone) done" + (peak.map { " · peak \($0) bpm" } ?? "") + ". How many reps, and what weight?"
        if let peak, peak >= Int(Double(maxHR) * 0.92) { text += " That peak was near your maximum; rest fully before the next one." }
        message = text
        haptics.notificationOccurred(.success)
        pushWatch(nudge: ("setEnded", "Set \(setsDone) done. Reps and weight?"))
    }

    func saveSet(reps: Int?, weightKg: Double?) {
        guard let pendingSet else { return }
        pendingSet.reps = reps
        pendingSet.weightKg = weightKg
        plans.update(pendingSet)
        self.pendingSet = nil
        advanceIfExerciseDone()
        if phase != .done { message = "Logged. " + restAdvice + "." }
        pushWatch()
    }

    func skipExercise() {
        guard exerciseIndex + 1 < exercises.count else { phase = .done; message = "That's the plan for today. " + summaryLine(); return }
        exerciseIndex += 1
        plans.currentExercise = exercise?.name
        cappedRests = 0
        if let exercise { message = "Moved on. Next: \(exercise.name). \(describe(exercise))." }
    }

    func choose(_ index: Int) {
        guard index < exercises.count else { return }
        exerciseIndex = index
        plans.currentExercise = exercise?.name
        if let exercise { message = "Now: \(exercise.name). \(describe(exercise))." }
    }

    private func watchOverload() {
        guard let bpm = live.bpm else { highSince = nil; return }
        let ceiling = Int(Double(maxHR) * 0.95)
        if bpm >= ceiling {
            if highSince == nil { highSince = .now }
            if let since = highSince, Date().timeIntervalSince(since) >= 20, warning == nil {
                warning = "Heart rate \(bpm), at your maximum. Stop the set and rest until it's well down."
                haptics.notificationOccurred(.warning)
                notify("Stop and rest", "Heart rate \(bpm) bpm is at your maximum.")
                pushWatch(nudge: ("warning", warning!))
            }
        } else {
            highSince = nil
            if warning?.hasPrefix("Heart rate") == true, bpm < Int(Double(maxHR) * 0.85) { warning = nil }
        }
    }

    private func describe(_ exercise: PlanResponse.Exercise) -> String {
        let first = exercise.sets.first
        var text = "\(exercise.sets.count) sets of \(first?.label ?? "—")"
        if let load = first?.load { text += " at \(load)" }
        if let rest = first?.rest_s { text += ", \(rest) s rest" }
        if let rpe = exercise.target_rpe { text += String(format: ", RPE %.0f", rpe) }
        return text
    }

    /// What the watch shows: exercise, set, phase, rest, next prescription.
    func watchState() -> [String: Any]? {
        guard active else { return nil }
        var state: [String: Any] = ["phase": phaseName, "message": message, "setsDone": setsDone, "setsPrescribed": setsPrescribed, "pendingSet": pendingSet != nil]
        if let exercise { state["exercise"] = exercise.name }
        if let next = nextPrescription { state["next"] = next.label + (next.load.map { " · \($0)" } ?? "") }
        if let target = live.restTarget { state["restTarget"] = target }
        if let elapsed = live.restElapsed { state["restElapsed"] = elapsed }
        if let planned = nextPrescription?.rest_s { state["restPlanned"] = planned }
        if let warning { state["warning"] = warning }
        if let last = plans.logs(forExercise: exercise?.name ?? "").first, let reps = last.reps { state["lastReps"] = reps; if let kg = last.weightKg { state["lastKg"] = kg } }
        return state
    }

    private var phaseName: String {
        switch phase {
        case .idle: return "idle"
        case .ready: return "ready"
        case .working: return "working"
        case .resting: return "resting"
        case .done: return "done"
        }
    }

    private func pushWatch(nudge: (String, String)? = nil) {
        WatchContext.shared.updateGuide(watchState())
        if let nudge { WatchContext.shared.sendNudge(kind: nudge.0, text: nudge.1) }
    }

    func summaryLine() -> String {
        let today = plans.logs()
        let volume = today.reduce(0) { $0 + Double($1.reps ?? 0) * ($1.weightKg ?? 0) }
        let peak = today.compactMap(\.peakBPM).max()
        var parts = ["\(today.count) sets"]
        if volume > 0 { parts.append(String(format: "%.0f kg volume", volume)) }
        if let peak { parts.append("peak \(peak) bpm") }
        return parts.joined(separator: ", ") + "."
    }

    /// What to hand the coach for a review.
    func reviewDraft() -> String {
        let today = plans.logs()
        let lines = exercises.map { exercise -> String in
            let logs = today.filter { $0.exerciseName == exercise.name }
            let sets = logs.map { ($0.reps.map { "\($0)" } ?? "?") + ($0.weightKg.map { "×\(Int($0))kg" } ?? "") + ($0.peakBPM.map { "@\($0)" } ?? "") }.joined(separator: ", ")
            return "\(exercise.name): \(logs.count)/\(exercise.sets.count) sets" + (sets.isEmpty ? "" : " (\(sets))")
        }
        return "Review today's workout against the plan and tell me what to change next time. " + lines.joined(separator: "; ")
    }

    private func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notify(_ title: String, _ body: String) {
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "guide-" + UUID().uuidString, content: content, trigger: nil))
    }
}
