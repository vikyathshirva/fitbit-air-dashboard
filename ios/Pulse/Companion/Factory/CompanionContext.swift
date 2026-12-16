import Foundation

/// What every template knows about the user: goal, targets, today's intake,
/// readiness, recent sessions, the plan, and the last few turns of the
/// conversation. One builder, shared by every tab. Kept under about 2 KB.
struct CompanionContext {
    var profile: ProfileExtra
    var intake: FoodStore.DayBalance
    var gtg: Scores.GTG?
    var sleep: Scores.Sleep?
    var load: TrainingMetrics.LoadSummary?
    var sessions: [SessionSummary]
    var plan: PlanResponse?
    var routine: PlanResponse.Day?
    var recentTurns: [String]
    var localTime: String
    var goal: Goal?
    var currentWeightKg: Double?
    var weeklyWeightChange: Double?
    var waterTodayMl: Double?
    var briefing: String?
    var fullPlan = false

    func json() -> String {
        var object: [String: Any] = ["local_time": localTime, "cuisine_hint": profile.cuisineHint]
        var person: [String: Any] = [:]
        if let kg = profile.kg { person["kg"] = kg }
        if let age = profile.age { person["age"] = age }
        if profile.sex != "unspecified" { person["sex"] = profile.sex }
        if let height = profile.heightCm { person["height_cm"] = height }
        person["goal"] = profile.goalOffset < 0 ? "lose fat, \(Int(-profile.goalOffset)) kcal/day deficit" : profile.goalOffset > 0 ? "gain, \(Int(profile.goalOffset)) kcal/day surplus" : "maintain"
        person["protein_g_per_kg"] = profile.proteinPerKg
        if let goal {
            var g: [String: Any] = ["kind": goal.kind.rawValue, "text": goal.text, "days_left": goal.daysLeft, "deadline": goal.deadline.formatted(.dateTime.day().month(.abbreviated).year())]
            if let start = goal.startWeightKg { g["start_kg"] = start }
            if let target = goal.targetWeightKg { g["target_kg"] = target }
            if let progress = goal.weightProgress(current: currentWeightKg) { g["weight_progress_pct"] = Int((progress * 100).rounded()) }
            g["time_elapsed_pct"] = Int((goal.timeFraction * 100).rounded())
            object["goal"] = g
        }
        if let currentWeightKg { person["current_kg"] = currentWeightKg }
        if let change = weeklyWeightChange { person["weight_change_pct_per_week"] = (change * 1000).rounded() / 10 }
        if let waterTodayMl { person["water_today_ml"] = Int(waterTodayMl) }
        object["profile"] = person
        var today: [String: Any] = ["eaten_kcal": Int(intake.intake.rounded()), "protein_g": Int(intake.protein.rounded()),
                                    "carbs_g": Int(intake.carbs.rounded()), "fat_g": Int(intake.fat.rounded())]
        if let target = intake.target { today["target_kcal"] = Int(target.rounded()) }
        if let remaining = intake.remaining { today["remaining_kcal"] = Int(remaining.rounded()) }
        if let protein = intake.proteinTarget { today["protein_target_g"] = Int(protein.rounded()) }
        if let burned = intake.burned { today["burned_so_far_kcal"] = Int(burned.rounded()) }
        object["today"] = today
        if let gtg {
            var readiness: [String: Any] = ["score": Int(gtg.score), "band": gtg.band.rawValue, "reason": gtg.reason, "confidence": gtg.confidence.rawValue]
            if let sleep { readiness["sleep_hours"] = (sleep.asleepHours * 10).rounded() / 10; readiness["sleep_score"] = Int(sleep.score) }
            if let load { readiness["week_load"] = Int(load.weekTotal.rounded()); if let acwr = load.acwr { readiness["acute_chronic_ratio"] = (acwr * 100).rounded() / 100 } }
            object["readiness"] = readiness
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE d MMM"
        object["recent_sessions"] = sessions.prefix(5).map { session -> [String: Any] in
            var entry: [String: Any] = ["date": formatter.string(from: session.endedDate), "minutes": Int(((session.tracked ?? 0) / 60).rounded()), "mode": session.mode ?? "cardio"]
            if let times = session.times, times.count == 4 { entry["zone_minutes"] = times.map { Int(($0 / 60).rounded()) } }
            if let kcal = session.kcal { entry["kcal"] = Int(kcal.rounded()) }
            return entry
        }
        if let plan {
            var summary: [String: Any] = ["name": plan.name, "goal": plan.goal, "weeks": plan.weeks.count,
                                          "days_per_week": plan.weeks.first?.days.count ?? 0]
            if let routine { summary["today"] = routine.focus + ": " + routine.exercises.map { "\($0.name) \($0.sets.count)×\($0.sets.first?.label ?? "")" }.joined(separator: ", ") }
            if fullPlan {
                summary["weeks"] = plan.weeks.enumerated().map { weekIndex, week in
                    ["week": weekIndex + 1, "days": week.days.map { day in
                        ["weekday": day.weekday, "focus": day.focus, "exercises": day.exercises.map { "\($0.name) \($0.sets.count)×\($0.sets.first?.label ?? "")" + ($0.sets.first?.rest_s.map { " rest \($0)s" } ?? "")}]
                    }]
                }
            }
            object["plan"] = summary
        }
        if let briefing { object["todays_briefing"] = briefing }
        if !recentTurns.isEmpty { object["recent_conversation"] = recentTurns }
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
