import Charts
import SwiftUI

/// Food & drink: a day or a week, the headline verdict, the target card,
/// macro goals with range chips, meal slots with their own Log buttons, and
/// the weekly intake and protein charts.
struct DayView: View {
    @EnvironmentObject private var store: FoodStore
    @EnvironmentObject private var session: CompanionSession
    @Environment(\.dismiss) private var dismiss
    @State private var period = 0          // 0 day, 1 week
    @State private var day = Date()
    @State private var weekMetric = 0      // 0 intake, 1 protein
    @State private var showProfile = false
    var onLog: ((String) -> Void)?

    private let kinds = [("breakfast", "sunrise"), ("lunch", "fork.knife"), ("dinner", "moon.stars"), ("snack", "leaf")]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("Period", selection: $period) { Text("Day").tag(0); Text("Week").tag(1) }
                        .pickerStyle(.segmented)
                    dateRow
                    if period == 0 { dayContent } else { weekContent }
                    Text("Estimates. Burn is resting energy for the day so far plus the extra energy of Pulse sessions.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .background(Color.black)
            .navigationTitle("Food & drink")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button { showProfile = true } label: { Image(systemName: "slider.horizontal.3") } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $showProfile) { CompanionSettingsView() }
        }
        .preferredColorScheme(.dark)
    }

    private var dateRow: some View {
        HStack {
            Text(period == 0 ? (Calendar.current.isDateInToday(day) ? "Today" : day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                 : weekLabel)
                .font(.headline)
            Spacer()
            Button { shift(-1) } label: { Image(systemName: "chevron.left").padding(8).background(Color.white.opacity(0.08), in: Circle()) }
            Button { shift(1) } label: { Image(systemName: "chevron.right").padding(8).background(Color.white.opacity(0.08), in: Circle()) }
                .disabled(Calendar.current.isDateInToday(day))
            Button { day = Date() } label: { Image(systemName: "arrow.counterclockwise").padding(8).background(Color.white.opacity(0.08), in: Circle()) }
                .disabled(Calendar.current.isDateInToday(day))
        }
        .foregroundStyle(.white)
    }

    private func shift(_ direction: Int) {
        let step = period == 0 ? 1 : 7
        day = min(Date(), Calendar.current.date(byAdding: .day, value: direction * step, to: day)!)
    }

    private var weekDays: [Date] { (0..<7).reversed().map { Calendar.current.date(byAdding: .day, value: -$0, to: day)! } }

    private var weekLabel: String {
        let first = weekDays.first!, last = weekDays.last!
        return first.formatted(.dateTime.day()) + "–" + last.formatted(.dateTime.day().month(.abbreviated))
    }

    // MARK: Day

    private var dayContent: some View {
        let balance = store.balance(on: day)
        let meals = store.meals(on: day)
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(meals.isEmpty ? "No data" : "\(Int(balance.intake.rounded()))").font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                    if !meals.isEmpty { Text("kcal eaten").font(.title3).foregroundStyle(.secondary) }
                }
                Text(verdict(balance, meals: meals)).font(.subheadline).foregroundStyle(.secondary)
            }
            card("Your progress") {
                targetRow("Daily target", balance.target.map { "\(Int($0.rounded())) kcal" } ?? "Set up")
                targetRow("Intake", meals.isEmpty ? "No data" : "\(Int(balance.intake.rounded())) kcal")
                targetRow("Burned so far", balance.burned.map { "\(Int($0.rounded())) kcal" } ?? "Needs body details")
                Divider().overlay(Color.white.opacity(0.2))
                if let remaining = balance.remaining {
                    targetRow(remaining >= 0 ? "Under target" : "Over target", "\(Int(abs(remaining).rounded())) kcal", tint: remaining >= 0 ? .green : .orange)
                } else {
                    targetRow("Calories under target", "Not calculated")
                }
                if balance.target == nil {
                    Button("Add weight, height and age to set a target") { showProfile = true }.font(.footnote)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Macro goals").font(.headline)
                Text("Balancing carbs, protein and fat supports energy, recovery and body composition.").font(.footnote).foregroundStyle(.secondary)
                macroRow("Protein", balance.protein, range: balance.proteinTarget.map { ($0 * 0.9, $0 * 1.2) }, color: Color(hex: "#41c6ff"))
                macroRow("Carbs", balance.carbs, range: balance.target.map { ($0 * 0.45 / 4, $0 * 0.6 / 4) }, color: Color(hex: "#45e7a4"))
                macroRow("Fat", balance.fat, range: balance.target.map { ($0 * 0.25 / 9, $0 * 0.35 / 9) }, color: Color(hex: "#ffb73e"))
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack { Text("Logged food").font(.headline); Spacer(); Text("Total \(Int(balance.intake.rounded())) kcal").foregroundStyle(.secondary).font(.subheadline) }
                ForEach(kinds, id: \.0) { kind, symbol in
                    let logged = meals.filter { $0.kind == kind }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            Image(systemName: symbol).frame(width: 22).foregroundStyle(.secondary)
                            Text(kind.capitalized).font(.subheadline.weight(.semibold))
                            Spacer()
                            if !logged.isEmpty { Text("\(Int(logged.reduce(0) { $0 + $1.kcal }.rounded())) kcal").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
                            if Calendar.current.isDateInToday(day) {
                                Button("Log") { onLog?(kind); dismiss() }
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 16).padding(.vertical, 7)
                                    .background(Color(hex: "#0a84ff"), in: Capsule()).foregroundStyle(.white)
                            }
                        }
                        ForEach(logged, id: \.id) { meal in
                            HStack(alignment: .top) {
                                Text(meal.items.sorted { $0.order < $1.order }.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Text(meal.loggedAt, style: .time).font(.caption2).foregroundStyle(.secondary)
                            }
                            .padding(.leading, 34)
                            .contextMenu {
                                Button("Delete", role: .destructive) {
                                    let ids = meal.healthSampleIds
                                    store.delete(meal)
                                    Task { await HealthWriter.shared.remove(sampleIds: ids) }
                                }
                            }
                        }
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }

    private func verdict(_ balance: FoodStore.DayBalance, meals: [Meal]) -> String {
        if meals.isEmpty { return "Log what you eat to see your intake against your target." }
        guard let remaining = balance.remaining else { return "Add your body details to get a calorie target." }
        if remaining >= 0 { return "\(Int(remaining.rounded())) kcal left today" + (balance.proteinTarget.map { " · protein \(Int(balance.protein.rounded())) of \(Int($0.rounded())) g" } ?? "") }
        return "\(Int(-remaining.rounded())) kcal over target"
    }

    private func targetRow(_ title: String, _ value: String, tint: Color = .white) -> some View {
        HStack {
            Text(title).font(.subheadline)
            Spacer()
            Text(value).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(tint)
                .padding(.horizontal, 10).padding(.vertical, 4).background(Color.white.opacity(0.08), in: Capsule())
        }
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }

    private func macroRow(_ title: String, _ value: Double, range: (Double, Double)?, color: Color) -> some View {
        let status: (String, Color)? = range.map { value < $0.0 ? ("Below range", .orange) : value > $0.1 ? ("Above range", .orange) : ("In range", .green) }
        let scale = range.map { $0.1 * 1.3 } ?? max(value, 1)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Text("· \(Int(value.rounded())) g" + (range.map { " of \(Int($0.0.rounded()))–\(Int($0.1.rounded()))" } ?? "")).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                if let status { Text(status.0).font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 4).background(status.1.opacity(0.25), in: Capsule()).foregroundStyle(status.1) }
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    if let range {
                        Capsule().fill(color.opacity(0.25))
                            .frame(width: proxy.size.width * (range.1 - range.0) / scale)
                            .offset(x: proxy.size.width * range.0 / scale)
                    }
                    Capsule().fill(color).frame(width: proxy.size.width * min(1, value / scale))
                }
            }
            .frame(height: 10)
        }
    }

    // MARK: Week

    private var weekContent: some View {
        let days = weekDays
        let rows = days.map { (date: $0, balance: store.balance(on: $0), logged: !store.meals(on: $0).isEmpty) }
        let logged = rows.filter(\.logged)
        let target = store.profile.kcalTarget
        let proteinTarget = store.profile.proteinTarget
        let avgIntake = logged.isEmpty ? 0 : logged.reduce(0) { $0 + $1.balance.intake } / Double(logged.count)
        let avgProtein = logged.isEmpty ? 0 : logged.reduce(0) { $0 + $1.balance.protein } / Double(logged.count)
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                if weekMetric == 0 {
                    if let target, !logged.isEmpty {
                        let delta = avgIntake - target
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(Int(abs(delta).rounded()))").font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                            Text("kcal \(delta >= 0 ? "over" : "under") target per day (avg)").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Text(delta > 150 ? "Intake has trended above your target this week. Look for patterns, like weekends or late snacks."
                             : delta < -300 ? "Intake has run well under target. Make sure you are fuelling your sessions."
                             : "Intake has stayed close to your target this week.").font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text(logged.isEmpty ? "No data" : "\(Int(avgIntake.rounded()))").font(.system(size: 44, weight: .bold, design: .rounded))
                        Text(logged.isEmpty ? "Log meals to see the week." : "kcal per day (avg) · set a target in settings").font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(logged.isEmpty ? "No data" : "\(Int(avgProtein.rounded()))").font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                        if !logged.isEmpty { Text("g protein per day (avg)").font(.subheadline).foregroundStyle(.secondary) }
                    }
                    if let proteinTarget, !logged.isEmpty {
                        Text(avgProtein >= proteinTarget * 0.9 ? "You've kept protein near target. Consistency is what supports muscle and recovery."
                             : "Protein has run under target on most days; add a protein source to each meal.").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            Chart {
                ForEach(rows, id: \.date) { row in
                    if weekMetric == 0 {
                        BarMark(x: .value("Day", row.date, unit: .day), y: .value("kcal", row.logged ? row.balance.intake : 0))
                            .foregroundStyle(target.map { row.balance.intake > $0 ? Color.orange : Color(hex: "#41c6ff") } ?? Color(hex: "#41c6ff"))
                            .cornerRadius(8)
                    } else if row.logged {
                        LineMark(x: .value("Day", row.date, unit: .day), y: .value("g", row.balance.protein)).foregroundStyle(Color(hex: "#ffb73e")).interpolationMethod(.linear)
                        PointMark(x: .value("Day", row.date, unit: .day), y: .value("g", row.balance.protein))
                            .foregroundStyle(proteinTarget.map { abs(row.balance.protein - $0) <= $0 * 0.15 ? Color.green : Color(hex: "#ffb73e") } ?? Color(hex: "#ffb73e"))
                    }
                }
                if weekMetric == 0, let target {
                    RuleMark(y: .value("Target", target)).foregroundStyle(.white.opacity(0.35)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                        .annotation(position: .top, alignment: .trailing) { Text("target").font(.caption2).foregroundStyle(.secondary) }
                }
                if weekMetric == 1, let proteinTarget {
                    RectangleMark(yStart: .value("Low", proteinTarget * 0.9), yEnd: .value("High", proteinTarget * 1.2)).foregroundStyle(Color.green.opacity(0.15))
                }
            }
            .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) }
            .frame(height: 200)
            Picker("Metric", selection: $weekMetric) { Text("Intake").tag(0); Text("Protein").tag(1) }.pickerStyle(.segmented)
            VStack(spacing: 0) {
                ForEach(rows.reversed(), id: \.date) { row in
                    HStack {
                        Text(row.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))).font(.subheadline)
                        Spacer()
                        Text(row.logged ? (weekMetric == 0 ? "\(Int(row.balance.intake.rounded())) kcal" : "\(Int(row.balance.protein.rounded())) g") : "—")
                            .font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(row.logged ? .white : .secondary)
                    }
                    .padding(.vertical, 10)
                    Divider().overlay(Color.white.opacity(0.08))
                }
            }
            .padding(.horizontal, 14)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
        }
    }
}
