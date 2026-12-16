import Foundation

/// Applies the edits of a plan-adjust reply to a copy of the plan. Unknown
/// or unmatched edits are reported, never guessed at.
enum PlanEditor {
    struct Outcome { var plan: PlanResponse; var applied: [String]; var skipped: [String] }

    static func apply(_ edits: [PlanAdjustResponse.Edit], to original: PlanResponse) -> Outcome {
        var plan = original
        var applied: [String] = [], skipped: [String] = []
        for edit in edits {
            let where_ = "week \(edit.week) day \(edit.weekday)"
            guard edit.week >= 1, edit.week <= plan.weeks.count,
                  let dayIndex = plan.weeks[edit.week - 1].days.firstIndex(where: { $0.weekday == edit.weekday }) else {
                skipped.append("\(edit.op) at \(where_): no such day"); continue
            }
            let weekIndex = edit.week - 1
            func exerciseIndex() -> Int? {
                guard let name = edit.exercise else { return nil }
                return plan.weeks[weekIndex].days[dayIndex].exercises.firstIndex { $0.name.caseInsensitiveCompare(name) == .orderedSame }
            }
            let label = (edit.exercise ?? "day") + " (\(where_))"
            switch edit.op {
            case "set-reps":
                guard let index = exerciseIndex(), case .number(let reps)? = edit.value else { skipped.append("set-reps \(label)"); continue }
                if let setIndex = edit.set_index, setIndex >= 1, setIndex <= plan.weeks[weekIndex].days[dayIndex].exercises[index].sets.count {
                    plan.weeks[weekIndex].days[dayIndex].exercises[index].sets[setIndex - 1].reps = Int(reps)
                } else {
                    for i in plan.weeks[weekIndex].days[dayIndex].exercises[index].sets.indices { plan.weeks[weekIndex].days[dayIndex].exercises[index].sets[i].reps = Int(reps) }
                }
                applied.append("\(edit.exercise ?? "") reps → \(Int(reps))")
            case "set-load":
                guard let index = exerciseIndex(), case .string(let load)? = edit.value else { skipped.append("set-load \(label)"); continue }
                for i in plan.weeks[weekIndex].days[dayIndex].exercises[index].sets.indices { plan.weeks[weekIndex].days[dayIndex].exercises[index].sets[i].load = load }
                applied.append("\(edit.exercise ?? "") load → \(load)")
            case "set-rest":
                guard let index = exerciseIndex(), case .number(let rest)? = edit.value else { skipped.append("set-rest \(label)"); continue }
                for i in plan.weeks[weekIndex].days[dayIndex].exercises[index].sets.indices { plan.weeks[weekIndex].days[dayIndex].exercises[index].sets[i].rest_s = Int(rest) }
                applied.append("\(edit.exercise ?? "") rest → \(Int(rest)) s")
            case "add-set":
                guard let index = exerciseIndex(), let last = plan.weeks[weekIndex].days[dayIndex].exercises[index].sets.last else { skipped.append("add-set \(label)"); continue }
                plan.weeks[weekIndex].days[dayIndex].exercises[index].sets.append(last)
                applied.append("\(edit.exercise ?? "") +1 set")
            case "remove-set":
                guard let index = exerciseIndex(), plan.weeks[weekIndex].days[dayIndex].exercises[index].sets.count > 1 else { skipped.append("remove-set \(label)"); continue }
                let setIndex = edit.set_index ?? plan.weeks[weekIndex].days[dayIndex].exercises[index].sets.count
                guard setIndex >= 1, setIndex <= plan.weeks[weekIndex].days[dayIndex].exercises[index].sets.count else { skipped.append("remove-set \(label)"); continue }
                plan.weeks[weekIndex].days[dayIndex].exercises[index].sets.remove(at: setIndex - 1)
                applied.append("\(edit.exercise ?? "") −1 set")
            case "replace-exercise":
                guard let index = exerciseIndex(), case .string(let name)? = edit.value else { skipped.append("replace-exercise \(label)"); continue }
                plan.weeks[weekIndex].days[dayIndex].exercises[index].name = name
                applied.append("\(edit.exercise ?? "") → \(name)")
            case "remove-exercise":
                guard let index = exerciseIndex(), plan.weeks[weekIndex].days[dayIndex].exercises.count > 1 else { skipped.append("remove-exercise \(label)"); continue }
                plan.weeks[weekIndex].days[dayIndex].exercises.remove(at: index)
                applied.append("removed \(edit.exercise ?? "")")
            case "add-exercise":
                guard case .object(let object)? = edit.value, case .string(let name)? = object["name"] else { skipped.append("add-exercise \(label)"); continue }
                var sets: [PlanResponse.SetSpec] = []
                if case .array(let list)? = object["sets"] {
                    for item in list {
                        if case .object(let fields) = item, case .number(let reps)? = fields["reps"] {
                            var spec = PlanResponse.SetSpec(reps: Int(reps))
                            if case .number(let rest)? = fields["rest_s"] { spec.rest_s = Int(rest) }
                            if case .string(let load)? = fields["load"] { spec.load = load }
                            sets.append(spec)
                        }
                    }
                }
                if sets.isEmpty { sets = [PlanResponse.SetSpec(reps: 10, rest_s: 90), PlanResponse.SetSpec(reps: 10, rest_s: 90), PlanResponse.SetSpec(reps: 10, rest_s: 90)] }
                plan.weeks[weekIndex].days[dayIndex].exercises.append(PlanResponse.Exercise(name: name, sets: sets))
                applied.append("added \(name)")
            case "move-day":
                guard case .number(let weekday)? = edit.value, (1...7).contains(Int(weekday)),
                      !plan.weeks[weekIndex].days.contains(where: { $0.weekday == Int(weekday) }) else { skipped.append("move-day \(label)"); continue }
                plan.weeks[weekIndex].days[dayIndex].weekday = Int(weekday)
                applied.append("day \(edit.weekday) → \(Int(weekday))")
            case "note":
                guard let index = exerciseIndex(), case .string(let note)? = edit.value else { skipped.append("note \(label)"); continue }
                plan.weeks[weekIndex].days[dayIndex].exercises[index].notes = note
                applied.append("note on \(edit.exercise ?? "")")
            default:
                skipped.append("unknown op \(edit.op)")
            }
        }
        return Outcome(plan: plan, applied: applied, skipped: skipped)
    }
}
