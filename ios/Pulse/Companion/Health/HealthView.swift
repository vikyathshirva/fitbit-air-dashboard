import Charts
import SwiftUI

/// The GTG score with its reasons, then every metric with a week of trend,
/// its source, and what is missing on this phone.
struct HealthView: View {
    @EnvironmentObject private var health: HealthStore
    @EnvironmentObject private var model: HealthModel
    @EnvironmentObject private var food: FoodStore
    @State private var showCheckIn = false
    @State private var showSleepEntry = false
    @State private var refreshTick = 0
    @EnvironmentObject private var router: AppRouter
    @State private var span = 7
    @State private var showGoal = false
    @State private var planText: String?

    var body: some View {
        NavigationStack {
            List {
                goalSection
                gtgSection
                if health.available && !health.cache.authorised { connectSection }
                Section {
                    Picker("Span", selection: $span) { Text("Week").tag(7); Text("Month").tag(28) }.pickerStyle(.segmented)
                    row("HRV", metric: .hrv, unit: "ms", format: "%.0f")
                    row("Resting heart rate", metric: .restingHR, unit: "bpm", format: "%.0f")
                    row("Steps", metric: .steps, unit: "", format: "%.0f")
                    row("Active energy", metric: .activeEnergy, unit: "kcal", format: "%.0f")
                } header: { Text("Body").textCase(nil) }
                Section {
                    row("Blood oxygen", metric: .spo2, unit: "%", format: "%.0f", scale: 100)
                    row("Respiratory rate", metric: .respiratoryRate, unit: "/min", format: "%.1f")
                    row("Body temperature", metric: .bodyTemperature, unit: "°C", format: "%.1f")
                    row("Cardio fitness", metric: .vo2Max, unit: "VO₂max", format: "%.0f")
                } header: { Text("Vitals").textCase(nil) }
                sleepSection
                BodySection()
                trainingSection
                intakeSection
                Section {
                    Text("Scores are estimates for training decisions, not medical measurements. They are only as good as the inputs present on this phone.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Health")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { router.tab = 4 } label: { Label("Ask Coach", systemImage: "bubble.left.and.text.bubble.right") } } }
            .sheet(isPresented: $showGoal) { GoalSetupView(onPlan: { planText = $0 }) }
            .sheet(item: Binding(get: { planText.map { PlanSeed(text: $0) } }, set: { planText = $0?.text })) { seed in PlanCreateView(initialPrompt: seed.text) }
            .refreshable { await health.refresh(force: true); refreshTick += 1 }
            .task { await health.refresh(); await model.refreshBriefing(reason: Calendar.current.component(.hour, from: .now) < 12 ? "morning" : "update") }
            .sheet(isPresented: $showCheckIn) { CheckInView() }
            .sheet(isPresented: $showSleepEntry) { ManualSleepView() }
        }
        .preferredColorScheme(.dark)
    }

    private struct PlanSeed: Identifiable { var text: String; var id: String { text } }

    private var goalSection: some View {
        Section {
            if let goal = model.goal {
                Button { showGoal = true } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(goal.text).font(.headline).foregroundStyle(.white)
                            Spacer()
                            Image(systemName: "pencil").foregroundStyle(.secondary)
                        }
                        let current = model.body.latestWeight()?.0 ?? food.profile.kg
                        if let progress = goal.weightProgress(current: current), let start = goal.startWeightKg, let target = goal.targetWeightKg {
                            ProgressView(value: min(1, progress)).tint(progress >= goal.timeFraction ? .green : .orange)
                            Text(String(format: "%.1f of %.1f kg (%d%%) · %d days left", abs((current ?? start) - start), abs(target - start), Int(progress * 100), goal.daysLeft))
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            ProgressView(value: goal.timeFraction).tint(Color(hex: "#41c6ff"))
                            Text("\(goal.daysLeft) days left of \(goal.totalDays) · add a target weight to track progress").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                Button { showGoal = true } label: { Label("Set your goal", systemImage: "target") }
            }
        } header: { Text("Goal").textCase(nil) }
    }

    private var gtgSection: some View {
        let gtg = model.gtg
        return Section {
            VStack(alignment: .leading, spacing: 10) {
                if let briefing = model.briefing, Calendar.current.isDateInToday(briefing.at) {
                    Text(briefing.headline).font(.title3.weight(.bold)).fixedSize(horizontal: false, vertical: true)
                    ForEach(briefing.points, id: \.self) { point in
                        Label { Text(point).font(.subheadline).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "circle.fill").font(.system(size: 5)).padding(.top, 7) }
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Text(briefing.reason.capitalized + " · " + briefing.at.formatted(date: .omitted, time: .shortened) + (briefing.tokens > 0 ? String(format: " · %d tokens · %.2f¢", briefing.tokens, briefing.costUSD * 100) : ""))
                            .font(.caption2).foregroundStyle(.tertiary)
                        Spacer()
                        Button { Task { await model.refreshBriefing(reason: "refreshed", force: true) } } label: {
                            if model.briefingBusy { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.clockwise").font(.caption) }
                        }
                        .disabled(model.briefingBusy)
                    }
                } else {
                    Text(Coach.headline(gtg, model: model)).font(.title3.weight(.bold)).fixedSize(horizontal: false, vertical: true)
                    Text(Coach.body(gtg, model: model)).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button { Task { await model.refreshBriefing(reason: "refreshed", force: true) } } label: {
                        HStack(spacing: 6) { if model.briefingBusy { ProgressView().controlSize(.mini) }; Text(model.briefingBusy ? "Writing today's briefing…" : "Write today's briefing") }
                    }
                    .font(.footnote).disabled(model.briefingBusy)
                }
                if let error = model.briefingError { Text(error).font(.caption2).foregroundStyle(.orange) }
                Divider().overlay(Color.white.opacity(0.15))
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int(gtg.score))").font(.system(size: 48, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(gtg.band.rawValue).font(.title3.weight(.semibold)).foregroundStyle(bandColor(gtg.band))
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("GTG").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                        Text(gtg.confidence.rawValue + " confidence").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Text(gtg.reason).font(.subheadline)
                HStack(spacing: 6) {
                    component("HRV", gtg.hrv); component("Rest HR", gtg.restingHR); component("Sleep", gtg.sleep); component("Load", gtg.load)
                    component("Water", gtg.hydration); component("Weight", gtg.weightTrend)
                }
                Button(model.checkIn == nil ? "Morning check-in" : "Check-in done · energy \(model.checkIn!.energy), soreness \(model.checkIn!.soreness)") { showCheckIn = true }
                    .font(.footnote)
            }
            .padding(.vertical, 4)
        } header: {
            Text("Good to go · today").textCase(nil)
        } footer: {
            Text("HRV 30%, sleep 30%, load 25%, resting heart rate 15%, water 10%, weight trend 5%, each against your own baseline and goal; a hard day yesterday takes 10 off. Push ≥ 75, Maintain 55–74, Easy 40–54, Rest below 40.")
        }
    }

    private func component(_ title: String, _ value: Double?) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value.map { "\(Int($0))" } ?? "—").font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(value.map { $0 >= 50 ? Color.green : Color.orange } ?? .secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private func bandColor(_ band: Scores.Band) -> Color {
        switch band {
        case .push: return .green
        case .maintain: return Color(hex: "#41c6ff")
        case .easy: return .orange
        case .rest: return .red
        }
    }

    private var connectSection: some View {
        Section {
            Button {
                Task { await health.authorise() }
            } label: {
                Label("Connect Apple Health", systemImage: "heart.text.square")
            }
        } footer: {
            Text("Reads steps, distance, HRV, resting heart rate, sleep, active energy and workouts. With an Apple Watch the HRV, resting heart rate and sleep rows fill in; without one, this iPhone provides steps and distance.")
        }
    }

    private func row(_ title: String, metric: HealthStore.Metric, unit: String, format: String, scale: Double = 1) -> some View {
        let series = health.series(metric, days: span).map { $0.map { $0 * scale } }
        let today = series.last ?? nil
        let baseline = TrainingMetrics.baseline(health.series(metric).map { $0.map { $0 * scale } })
        return NavigationLink { TrendDetailView(config: Trends.health(metric, store: health, profile: food.profile)) } label: { HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline)
                Text(health.hasData(metric) ? (health.cache.sources[metric] ?? "Apple Health") : "Not available on this setup")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            if health.hasData(metric) {
                Sparkline(values: series, baseline: baseline?.mean).frame(width: span == 7 ? 70 : 100, height: 24)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(today.map { String(format: format, $0) } ?? "—").font(.subheadline.weight(.semibold).monospacedDigit())
                    if let baseline, let today {
                        let delta = today - baseline.mean
                        Text(String(format: "%@%.0f%@ vs 28 d", delta >= 0 ? "+" : "", delta, unit.isEmpty ? "" : " " + unit)).font(.caption2).foregroundStyle(.secondary)
                    } else if !unit.isEmpty {
                        Text(unit).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("—").foregroundStyle(.secondary)
            }
        } }
    }

    private var sleepSection: some View {
        Section {
            if let sleep = model.sleep {
                NavigationLink { TrendDetailView(config: Trends.health(.sleepAsleep, store: health, profile: food.profile)) } label: { HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sleep score").font(.subheadline)
                        Text(sleep.manual ? "Entered by hand" : (health.cache.sources[.sleepAsleep] ?? "Apple Health")).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(Int(sleep.score))").font(.title3.weight(.semibold).monospacedDigit())
                } }
                LabeledContent("Asleep", value: String(format: "%.1f h of %.1f h needed", sleep.asleepHours, food.profile.sleepNeedHours))
                LabeledContent("Efficiency", value: String(format: "%.0f%%", sleep.efficiency * 100))
                LabeledContent("Bedtime", value: sleep.consistent ? "Regular" : "Off your usual time")
                if health.hasData(.sleepAsleep) {
                    Sparkline(values: health.series(.sleepAsleep, days: span).map { $0.map { $0 / 3600 } }, baseline: food.profile.sleepNeedHours).frame(height: 28)
                }
            } else {
                Text("No sleep data. An Apple Watch writes sleep to Apple Health; otherwise enter last night by hand.").font(.footnote).foregroundStyle(.secondary)
            }
            Button(model.sleep?.manual == true ? "Edit last night" : "Enter last night by hand") { showSleepEntry = true }.font(.footnote)
        } header: { Text("Sleep").textCase(nil) }
    }

    private var trainingSection: some View {
        let load = model.loadSummary
        return Section {
            NavigationLink { TrendDetailView(config: Trends.load(model: model)) } label: { HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Training load").font(.subheadline)
                    Text("Pulse sessions" + (health.hasData(.workoutMinutes) ? " + Apple Health workouts" : "")).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Sparkline(values: model.loads.suffix(span == 7 ? 14 : 28).map { $0 }, baseline: nil).frame(width: 100, height: 24)
            } }
            LabeledContent("This week", value: String(format: "%.0f pts", load.weekTotal))
            LabeledContent("Acute · chronic", value: String(format: "%.1f · %.1f per day", load.acute, load.chronic))
            LabeledContent("Balance", value: load.acwr.map { String(format: "%.2f · %@", $0, $0 > 1.5 ? "spike" : $0 > 1.3 ? "pushing" : $0 >= 0.8 ? "steady" : "easing") } ?? "Needs 14 days")
            if let monotony = load.monotony { LabeledContent("Monotony", value: String(format: "%.1f%@", monotony, monotony > 2 ? " · add an easy day" : "")) }
        } header: { Text("Training").textCase(nil) }
    }

    private var intakeSection: some View {
        let balance = food.balance()
        return Section {
            NavigationLink { TrendDetailView(config: Trends.macro("intake", store: food)) } label: { LabeledContent("Eaten today", value: "\(Int(balance.intake.rounded())) kcal") }
            if let burned = balance.burned { LabeledContent("Burned so far", value: "\(Int(burned.rounded())) kcal") }
            if let remaining = balance.remaining { LabeledContent("Remaining", value: "\(Int(remaining.rounded())) kcal") }
            NavigationLink { TrendDetailView(config: Trends.macro("protein", store: food)) } label: { LabeledContent("Protein", value: "\(Int(balance.protein.rounded())) g" + (balance.proteinTarget.map { " of \(Int($0.rounded()))" } ?? "")) }
        } header: { Text("Intake").textCase(nil) }
    }
}

/// Plain-language reading of the score, from fixed templates; no model involved.
enum Coach {
    static func headline(_ gtg: Scores.GTG, model: HealthModel) -> String {
        let hard = gtg.yesterdayPenalty < 0
        switch gtg.band {
        case .push: return hard ? "Recovered well from yesterday: a good day to push" : "You're ready for a hard session today"
        case .maintain: return hard ? "Yesterday's session leaves today for a normal effort" : "A normal training day: hold your usual effort"
        case .easy: return hard ? "Yesterday's hard session leaves today for light recovery" : "Keep today easy and let the numbers come back"
        case .rest: return "Rest today: your body is asking for it"
        }
    }

    static func body(_ gtg: Scores.GTG, model: HealthModel) -> String {
        var parts = ["Your readiness score sits at \(Int(gtg.score))"]
        var because: [String] = []
        if let hrv = gtg.hrv, hrv < 40 { because.append("HRV is below your baseline") }
        if let hrv = gtg.hrv, hrv > 65 { because.append("HRV is above your baseline") }
        if let rhr = gtg.restingHR, rhr < 40 { because.append("resting heart rate is up") }
        if let sleep = gtg.sleep, sleep < 55 { because.append("last night's sleep was short") }
        if let load = gtg.load, load < 60 { because.append("training load has jumped this week") }
        if gtg.yesterdayPenalty < 0 { because.append("yesterday was a hard session") }
        if !because.isEmpty { parts[0] += " because " + because.prefix(2).joined(separator: " and ") }
        parts[0] += "."
        switch gtg.band {
        case .push: parts.append("Intervals, a long walk at pace or a heavy lift all fit today.")
        case .maintain: parts.append("A steady session in Zone 1 or 2, or your planned lift at normal weights.")
        case .easy: parts.append("A gentle walk keeps step momentum while your muscles repair.")
        case .rest: parts.append("Sleep, food and a short walk. Check again tomorrow.")
        }
        if gtg.confidence == .low { parts.append("Confidence is low: connect Apple Health or wear a watch for HRV and sleep.") }
        return parts.joined(separator: " ")
    }
}

struct Sparkline: View {
    let values: [Double?]
    let baseline: Double?

    var body: some View {
        Chart {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                if let value {
                    LineMark(x: .value("Day", index), y: .value("Value", value)).foregroundStyle(Color(hex: "#ff3547")).interpolationMethod(.monotone)
                    PointMark(x: .value("Day", index), y: .value("Value", value)).foregroundStyle(Color(hex: "#ff3547")).symbolSize(8)
                }
            }
            if let baseline { RuleMark(y: .value("Baseline", baseline)).foregroundStyle(.white.opacity(0.25)).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3])) }
        }
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .chartYScale(domain: .automatic(includesZero: false))
    }
}

struct CheckInView: View {
    @EnvironmentObject private var model: HealthModel
    @Environment(\.dismiss) private var dismiss
    @State private var energy = 3.0
    @State private var soreness = 2.0

    var body: some View {
        NavigationStack {
            Form {
                Section("How do you feel this morning?") {
                    VStack(alignment: .leading) { Text("Energy · \(Int(energy))"); Slider(value: $energy, in: 1...5, step: 1) }
                    VStack(alignment: .leading) { Text("Soreness · \(Int(soreness))"); Slider(value: $soreness, in: 1...5, step: 1) }
                }
                Section { Text("Moves the GTG score by up to 10 points either way.").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("Check-in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { model.checkIn = HealthModel.CheckIn(day: Meal.dayKey(.now), energy: Int(energy), soreness: Int(soreness)); dismiss() }
                }
            }
            .onAppear { if let saved = model.checkIn { energy = Double(saved.energy); soreness = Double(saved.soreness) } }
        }
        .presentationDetents([.medium])
    }
}

struct ManualSleepView: View {
    @EnvironmentObject private var model: HealthModel
    @Environment(\.dismiss) private var dismiss
    @State private var hours = 7.0

    var body: some View {
        NavigationStack {
            Form {
                Stepper(String(format: "Slept %.1f hours", hours), value: $hours, in: 0...14, step: 0.5)
                Text("Used for last night's sleep score when nothing has written sleep to Apple Health.").font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("Last night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { ManualSleep(day: Meal.dayKey(.now), asleepHours: hours).save(); model.objectWillChange.send(); dismiss() }
                }
            }
            .onAppear { if let saved = ManualSleep.load() { hours = saved.asleepHours } }
        }
        .presentationDetents([.medium])
    }
}
