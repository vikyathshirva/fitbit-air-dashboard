import Charts
import SwiftUI

/// The plan, today's routine with set logging, and each exercise's history.
struct TrainView: View {
    @EnvironmentObject private var plans: PlanStore
    @EnvironmentObject private var session: CompanionSession
    @State private var showCreate = false
    @State private var showAdjust = false
    @EnvironmentObject private var router: AppRouter
    @State private var manualExercise: String?
    @State private var confirmRemove = false

    var body: some View {
        NavigationStack {
            List {
                if let routine = plans.routine() {
                    todaySection(routine)
                } else if let plan = plans.activePlan {
                    restSection(plan)
                } else {
                    emptySection
                }
                if let plan = plans.activePlan, let full = plan.plan { planSection(plan, full) }
            }
            .navigationTitle("Train")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button { router.tab = 4 } label: { Label("Ask Coach", systemImage: "bubble.left.and.text.bubble.right") } }
                ToolbarItem(placement: .topBarTrailing) { Button { showCreate = true } label: { Image(systemName: plans.activePlan == nil ? "plus" : "arrow.triangle.2.circlepath") } }
            }
            .sheet(isPresented: $showCreate) { PlanCreateView() }
            .sheet(isPresented: $showAdjust) { PlanAdjustView() }
            .sheet(item: $plans.pendingSet) { log in SetEntryView(log: log) }
            .sheet(item: Binding(get: { manualExercise.map { ManualSet(exercise: $0) } }, set: { manualExercise = $0?.exercise })) { manual in
                ManualSetView(exercise: manual.exercise)
            }
        }
        .preferredColorScheme(.dark)
    }

    private struct ManualSet: Identifiable { var exercise: String; var id: String { exercise } }

    private var emptySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("No plan yet").font(.headline)
                Text("Describe what you want: days a week, equipment, time per session and the goal. You get a structured week back and today's routine appears here. Sets you log during a Pulse session attach to the exercise you're on.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Create a plan") { showCreate = true }.buttonStyle(.borderedProminent).tint(Color(hex: "#0a84ff"))
            }
            .padding(.vertical, 6)
        }
    }

    private func restSection(_ plan: PlanRecord) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("Rest day").font(.headline)
                if let (next, date) = plans.nextDay() {
                    Text("Next: \(next.focus) on \(date.formatted(.dateTime.weekday(.wide))).").font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: { Text("Today").textCase(nil) }
    }

    private func todaySection(_ routine: PlanStore.Routine) -> some View {
        let today = plans.logs()
        return Section {
            ForEach(routine.exercises, id: \.name) { exercise in
                let done = today.filter { $0.exerciseName == exercise.name }
                let current = plans.targetExercise(routine: routine) == exercise.name
                NavigationLink {
                    ExerciseDetailView(exercise: exercise)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(exercise.name).font(.subheadline.weight(.semibold))
                            if current { Text("current").font(.caption2.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 2).background(Color(hex: "#0a84ff").opacity(0.3), in: Capsule()) }
                            Spacer()
                            Text("\(done.count) of \(exercise.sets.count)").font(.caption.monospacedDigit()).foregroundStyle(done.count >= exercise.sets.count ? .green : .secondary)
                        }
                        Text(prescription(exercise)).font(.caption).foregroundStyle(.secondary)
                        if !done.isEmpty {
                            Text(done.map { setLine($0) }.joined(separator: " · ")).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                .swipeActions(edge: .leading) {
                    Button { plans.currentExercise = exercise.name } label: { Label("Current", systemImage: "scope") }.tint(Color(hex: "#0a84ff"))
                }
                .swipeActions(edge: .trailing) {
                    Button { manualExercise = exercise.name } label: { Label("Log set", systemImage: "plus") }.tint(.green)
                }
            }
        } header: {
            HStack {
                Text("Today · \(routine.day.focus)")
                Spacer()
                Text("Week \(routine.weekIndex + 1)").foregroundStyle(.secondary)
            }
            .textCase(nil)
        } footer: {
            Text("Start a Pulse session in Sets mode and each detected set is logged to the current exercise with its peak BPM and rest to ready. Swipe right to make an exercise current, left to log a set by hand.")
        }
    }

    private func prescription(_ exercise: PlanResponse.Exercise) -> String {
        let reps = exercise.sets.map(\.label)
        var text = "\(exercise.sets.count) × " + (Set(reps).count == 1 ? reps[0] : reps.joined(separator: "/"))
        if let load = exercise.sets.first?.load { text += " · \(load)" }
        if let rest = exercise.sets.first?.rest_s { text += " · rest \(rest)s" }
        if let zone = exercise.target_zone { text += " · Zone \(zone)" }
        if let rpe = exercise.target_rpe { text += String(format: " · RPE %.0f", rpe) }
        return text
    }

    private func setLine(_ log: SetLog) -> String {
        var parts: [String] = []
        if let reps = log.reps { parts.append("\(reps)" + (log.weightKg.map { String(format: "×%.1fkg", $0) } ?? "")) }
        else if let seconds = log.seconds { parts.append("\(seconds)s") }
        if let peak = log.peakBPM { parts.append("\(peak)bpm") }
        return parts.isEmpty ? "set \(log.setIndex)" : parts.joined(separator: " ")
    }

    private func planSection(_ record: PlanRecord, _ plan: PlanResponse) -> some View {
        Section {
            if let rationale = plan.rationale { Text(rationale).font(.footnote).foregroundStyle(.secondary) }
            ForEach(Array(plan.weeks.enumerated()), id: \.offset) { weekIndex, week in
                DisclosureGroup("Week \(weekIndex + 1)") {
                    ForEach(week.days, id: \.weekday) { day in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(weekdayName(day.weekday) + " · " + day.focus).font(.subheadline.weight(.semibold))
                            ForEach(day.exercises, id: \.name) { exercise in
                                Text(exercise.name + " · " + prescription(exercise)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Button { showAdjust = true } label: { Label("Adjust from last week", systemImage: "wand.and.stars") }
            Button("Remove this plan", role: .destructive) { confirmRemove = true }
        } header: {
            Text(plan.name).textCase(nil)
        } footer: {
            Text(plan.goal)
        }
        .confirmationDialog("Remove the plan? Logged sets are kept.", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { plans.remove(record) }
        }
    }

    private func weekdayName(_ weekday: Int) -> String {
        ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"][max(0, min(6, weekday - 1))]
    }
}

/// Describe the plan you want; the structured week comes back as a card to accept.
struct PlanCreateView: View {
    var initialPrompt: String?
    @EnvironmentObject private var plans: PlanStore
    @EnvironmentObject private var session: CompanionSession
    @Environment(\.dismiss) private var dismiss
    @State private var prompt = ""
    @State private var working = false
    @State private var result: PlanResponse?
    @State private var error: String?
    @State private var usage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Days a week, equipment, time, goal…", text: $prompt, axis: .vertical).lineLimit(3...6)
                    Button {
                        Task { await create() }
                    } label: {
                        HStack { if working { ProgressView().padding(.trailing, 6) }; Text(working ? "Writing the plan…" : "Create plan") }
                    }
                    .disabled(working || prompt.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: { Text("What do you want?").textCase(nil) } footer: {
                    Text("Your profile, zones, recent sessions and readiness go with the request so the plan fits your week.")
                }
                if let error { Section { Text(error).foregroundStyle(.orange) } }
                if let result {
                    Section {
                        Text(result.name).font(.headline)
                        if let rationale = result.rationale { Text(rationale).font(.footnote).foregroundStyle(.secondary) }
                        ForEach(result.weeks.first?.days ?? [], id: \.weekday) { day in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"][max(0, min(6, day.weekday - 1))] + " · " + day.focus).font(.subheadline.weight(.semibold))
                                ForEach(day.exercises, id: \.name) { exercise in
                                    Text("\(exercise.name) · \(exercise.sets.count) × \(exercise.sets.first?.label ?? "—")").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        if let usage { Text(usage).font(.caption2).foregroundStyle(.secondary) }
                        Button("Use this plan") { plans.adopt(result, prompt: prompt); dismiss() }.buttonStyle(.borderedProminent).tint(Color(hex: "#0a84ff"))
                    } header: { Text("Week 1 of \(result.weeks.count)").textCase(nil) }
                }
            }
            .onAppear {
                if prompt.isEmpty {
                    let goal = Goal.load()?.text
                    prompt = (initialPrompt ?? goal).map { $0 + ". 4 days a week, 45 minutes a session, " } ?? "4 days a week, hypertrophy, dumbbells and a bench, 45 minutes a session"
                }
            }
            .navigationTitle("New plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }

    private func create() async {
        working = true
        error = nil
        defer { working = false }
        do {
            let (plan, spent) = try await session.createPlan(prompt)
            result = plan
            usage = ChatEntryView.caption(ChatEntry.Usage(inputTokens: spent.inputTokens, outputTokens: spent.outputTokens, costUSD: spent.costUSD, seconds: 0))
        } catch {
            self.error = error.localizedDescription + " The raw reply is in the request log under the Food tab's settings."
        }
    }
}

/// Reps and weight for a set the monitor just detected.
struct SetEntryView: View {
    @EnvironmentObject private var plans: PlanStore
    @Environment(\.dismiss) private var dismiss
    let log: SetLog
    @State private var reps = ""
    @State private var weight = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Exercise", value: log.exerciseName)
                    if let peak = log.peakBPM { LabeledContent("Peak heart rate", value: "\(peak) bpm") }
                    if let seconds = log.seconds { LabeledContent("Length", value: "\(seconds) s") }
                } header: { Text("Set \(log.setIndex) detected").textCase(nil) }
                Section {
                    HStack { Text("Reps"); Spacer(); TextField("—", text: $reps).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 80) }
                    HStack { Text("Weight"); Spacer(); TextField("—", text: $weight).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80); Text("kg").foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Log the set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        log.reps = Int(reps)
                        log.weightKg = Double(weight.replacingOccurrences(of: ",", with: "."))
                        plans.update(log)
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let last = plans.logs(forExercise: log.exerciseName).first(where: { $0.id != log.id }) {
                    reps = last.reps.map(String.init) ?? ""
                    weight = last.weightKg.map { String(format: "%g", $0) } ?? ""
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct ManualSetView: View {
    @EnvironmentObject private var plans: PlanStore
    @Environment(\.dismiss) private var dismiss
    let exercise: String
    @State private var reps = ""
    @State private var weight = ""

    var body: some View {
        NavigationStack {
            Form {
                HStack { Text("Reps"); Spacer(); TextField("—", text: $reps).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 80) }
                HStack { Text("Weight"); Spacer(); TextField("—", text: $weight).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80); Text("kg").foregroundStyle(.secondary) }
            }
            .navigationTitle(exercise)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Log") {
                        plans.logSet(exercise: exercise, reps: Int(reps), weightKg: Double(weight.replacingOccurrences(of: ",", with: ".")), routine: plans.routine())
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let last = plans.logs(forExercise: exercise).first {
                    reps = last.reps.map(String.init) ?? ""
                    weight = last.weightKg.map { String(format: "%g", $0) } ?? ""
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Sets over time for one exercise: volume, peak heart rate, rest to ready.
struct ExerciseDetailView: View {
    @EnvironmentObject private var plans: PlanStore
    let exercise: PlanResponse.Exercise

    var body: some View {
        let history = plans.performance(forExercise: exercise.name)
        List {
            Section {
                ExerciseHowToView(name: exercise.name)
            } header: { Text("How to do it").textCase(nil) }
            if history.count > 1 {
                Section("Peak heart rate per session") {
                    Chart(history) { entry in
                        if let peak = entry.peakBPM {
                            LineMark(x: .value("Day", entry.day), y: .value("bpm", peak)).foregroundStyle(Color(hex: "#ff3547"))
                            PointMark(x: .value("Day", entry.day), y: .value("bpm", peak)).foregroundStyle(Color(hex: "#ff3547"))
                        }
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 140)
                }
                Section("Volume per session") {
                    Chart(history) { entry in
                        BarMark(x: .value("Day", entry.day), y: .value("kg", entry.volume)).foregroundStyle(Color(hex: "#41c6ff")).cornerRadius(4)
                    }
                    .frame(height: 120)
                }
            }
            Section("Sessions") {
                if history.isEmpty { Text("No sets logged yet.").foregroundStyle(.secondary) }
                ForEach(history.reversed()) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.day).font(.subheadline.weight(.semibold))
                        Text("\(entry.sets) sets" + (entry.volume > 0 ? String(format: " · %.0f kg volume", entry.volume) : "")
                             + (entry.peakBPM.map { " · peak \($0) bpm" } ?? "") + (entry.meanToTarget.map { String(format: " · ready in %.0f s", $0) } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Logged sets") {
                ForEach(plans.logs(forExercise: exercise.name)) { log in
                    HStack {
                        Text(log.loggedAt.formatted(.dateTime.day().month(.abbreviated).hour().minute())).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text((log.reps.map { "\($0) reps" } ?? "—") + (log.weightKg.map { String(format: " · %.1f kg", $0) } ?? "") + (log.peakBPM.map { " · \($0) bpm" } ?? ""))
                            .font(.caption.monospacedDigit())
                    }
                    .swipeActions { Button(role: .destructive) { plans.delete(log) } label: { Label("Delete", systemImage: "trash") } }
                }
            }
        }
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
