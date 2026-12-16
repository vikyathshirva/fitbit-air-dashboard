import Charts
import SwiftUI

/// Food & drink: a day or a week, the headline verdict, the target card,
/// macro goals with range chips, meal slots with their own Log buttons, and
/// the weekly intake and protein charts.
struct DayView: View {
    var embedded = false
    @EnvironmentObject private var store: FoodStore
    @EnvironmentObject private var session: CompanionSession
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dismiss) private var dismiss
    @State private var period = 0          // 0 day, 1 week, 2 month, 3 three months, 4 year
    @State private var day = Date()
    @State private var weekMetric = 0      // 0 intake, 1 protein
    @State private var showProfile = false
    var onLog: ((String) -> Void)?

    private let kinds = [("breakfast", "sunrise"), ("lunch", "fork.knife"), ("dinner", "moon.stars"), ("snack", "leaf")]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("Period", selection: $period) { Text("D").tag(0); Text("W").tag(1); Text("M").tag(2); Text("3M").tag(3); Text("Y").tag(4) }
                        .pickerStyle(.segmented)
                    dateRow
                    if period == 0 { dayContent } else { rangeContent }
                    Text("Estimates. Burn is resting energy for the day so far plus the extra energy of Pulse sessions.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(16)
                .padding(.bottom, embedded ? 72 : 0)
            }
            .background(Color.black)
            .navigationTitle(embedded ? "Food" : "Food & drink")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button { showProfile = true } label: { Image(systemName: "slider.horizontal.3") } }
                if embedded {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            let balance = store.balance()
                            router.coachDraft = "About my food today: \(Int(balance.intake.rounded())) kcal eaten" + (balance.remaining.map { ", \(Int($0.rounded())) left" } ?? "") + ", protein \(Int(balance.protein.rounded())) g. "
                            router.tab = 4
                        } label: { Label("Ask the coach", systemImage: "bubble.left.and.text.bubble.right") }
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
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

    private var rangeDays: Int { [1, 7, 30, 91, 365][period] }

    private func shift(_ direction: Int) {
        day = min(Date(), Calendar.current.date(byAdding: .day, value: direction * rangeDays, to: day)!)
    }

    private var rangeStart: Date { Calendar.current.startOfDay(for: Calendar.current.date(byAdding: .day, value: -(rangeDays - 1), to: day)!) }

    private var weekLabel: String {
        let first = rangeStart, last = day
        if period == 4 { return first.formatted(.dateTime.month(.abbreviated).year()) + " – " + last.formatted(.dateTime.month(.abbreviated).year()) }
        return first.formatted(.dateTime.day().month(.abbreviated)) + " – " + last.formatted(.dateTime.day().month(.abbreviated))
    }

    /// One chart point: a day, a week or a month, averaged over the days that have meals.
    private struct Bucket: Identifiable {
        var start: Date
        var label: String
        var intake: Double
        var protein: Double
        var carbs: Double
        var fat: Double
        var loggedDays: Int
        var id: Date { start }
    }

    private func buckets() -> [Bucket] {
        let calendar = Calendar.current
        let totals = store.dailyTotals(from: rangeStart, to: calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day))!)
        let days = (0..<rangeDays).reversed().map { calendar.date(byAdding: .day, value: -$0, to: calendar.startOfDay(for: day))! }
        func key(_ date: Date) -> Date {
            switch period {
            case 3: return calendar.date(from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date))!
            case 4: return calendar.date(from: calendar.dateComponents([.year, .month], from: date))!
            default: return date
            }
        }
        var grouped: [Date: [Date]] = [:]
        for date in days { grouped[key(date), default: []].append(date) }
        return grouped.keys.sorted().map { start in
            let members = grouped[start]!
            let logged = members.compactMap { totals[Meal.dayKey($0)] }
            let count = max(1, logged.count)
            let label: String
            switch period {
            case 1: label = start.formatted(.dateTime.weekday(.narrow))
            case 2: label = start.formatted(.dateTime.day())
            case 3: label = start.formatted(.dateTime.day().month(.abbreviated))
            default: label = start.formatted(.dateTime.month(.narrow))
            }
            return Bucket(start: start, label: label, intake: logged.reduce(0) { $0 + $1.intake } / Double(count),
                          protein: logged.reduce(0) { $0 + $1.protein } / Double(count),
                          carbs: logged.reduce(0) { $0 + $1.carbs } / Double(count),
                          fat: logged.reduce(0) { $0 + $1.fat } / Double(count), loggedDays: logged.count)
        }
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
                Text("Balancing carbs, protein and fat supports energy, recovery and body composition. Tap one for its trend.").font(.footnote).foregroundStyle(.secondary)
                NavigationLink { TrendDetailView(config: Trends.macro("protein", store: store)) } label: { macroRow("Protein", balance.protein, range: balance.proteinTarget.map { ($0 * 0.9, $0 * 1.2) }, color: Color(hex: "#41c6ff")) }
                NavigationLink { TrendDetailView(config: Trends.macro("carbs", store: store)) } label: { macroRow("Carbs", balance.carbs, range: balance.target.map { ($0 * 0.45 / 4, $0 * 0.6 / 4) }, color: Color(hex: "#45e7a4")) }
                NavigationLink { TrendDetailView(config: Trends.macro("fat", store: store)) } label: { macroRow("Fat", balance.fat, range: balance.target.map { ($0 * 0.25 / 9, $0 * 0.35 / 9) }, color: Color(hex: "#ffb73e")) }
            }
            .buttonStyle(.plain)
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
                                Button("Log") { onLog?(kind); if !embedded { dismiss() } }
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
                Text("\(Int(value.rounded())) g").font(.subheadline.weight(.semibold).monospacedDigit())
                if let range { Text("ideal \(Int(range.0.rounded()))–\(Int(range.1.rounded())) g").font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.75)) }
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

    // MARK: Week, month, three months, year

    private var rangeContent: some View {
        let points = buckets()
        let logged = points.filter { $0.loggedDays > 0 }
        let target = store.profile.kcalTarget
        let proteinTarget = store.profile.proteinTarget
        let totalDays = logged.reduce(0) { $0 + $1.loggedDays }
        let avgIntake = totalDays == 0 ? 0 : logged.reduce(0) { $0 + $1.intake * Double($1.loggedDays) } / Double(totalDays)
        let avgProtein = totalDays == 0 ? 0 : logged.reduce(0) { $0 + $1.protein * Double($1.loggedDays) } / Double(totalDays)
        let unit = period == 3 ? "week" : period == 4 ? "month" : "day"
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                if weekMetric != 1 {
                    if let target, totalDays > 0 {
                        let delta = avgIntake - target
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(Int(abs(delta).rounded()))").font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                            Text("kcal \(delta >= 0 ? "over" : "under") target per day (avg)").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Text(delta > 150 ? "Intake has trended above your target. Look for patterns, like weekends or late snacks."
                             : delta < -300 ? "Intake has run well under target. Make sure you are fuelling your sessions."
                             : "Intake has stayed close to your target.").font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text(totalDays == 0 ? "No data" : "\(Int(avgIntake.rounded()))").font(.system(size: 44, weight: .bold, design: .rounded))
                        Text(totalDays == 0 ? "Log meals to see this period." : "kcal per day (avg) · set a target in settings").font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(totalDays == 0 ? "No data" : "\(Int(avgProtein.rounded()))").font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                        if totalDays > 0 { Text("g protein per day (avg)").font(.subheadline).foregroundStyle(.secondary) }
                    }
                    if let proteinTarget, totalDays > 0 {
                        Text(avgProtein >= proteinTarget * 0.9 ? "You've kept protein near target. Consistency is what supports muscle and recovery."
                             : "Protein has run under target on most days; add a protein source to each meal.").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Text("\(totalDays) of \(rangeDays) days logged · one bar per \(unit)").font(.caption2).foregroundStyle(.secondary)
            }
            // Calories: intake bars against the target line and, where body details exist, the burn.
            VStack(alignment: .leading, spacing: 6) {
                Text("Calories").font(.headline)
                Chart {
                    ForEach(points) { point in
                        BarMark(x: .value("When", point.label), y: .value("kcal", point.loggedDays > 0 ? point.intake : 0))
                            .foregroundStyle(target.map { point.intake > $0 ? Color.orange : Color(hex: "#41c6ff") } ?? Color(hex: "#41c6ff"))
                            .cornerRadius(period == 2 ? 2 : 6)
                    }
                    if let target {
                        RuleMark(y: .value("Target", target)).foregroundStyle(.white.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            .annotation(position: .top, alignment: .trailing) { Text("target \(Int(target))").font(.caption2).foregroundStyle(.secondary) }
                    }
                    if period <= 2, store.profile.bmr != nil {
                        ForEach(points) { point in
                            if let burned = burnedPerDay[point.start] {
                                LineMark(x: .value("When", point.label), y: .value("Burned", burned)).foregroundStyle(Color(hex: "#ff3547")).interpolationMethod(.monotone)
                                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                            }
                        }
                    }
                }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: period == 2 ? 6 : period == 3 ? 7 : 12)) { _ in AxisValueLabel() } }
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) }
                .frame(height: 200)
                HStack(spacing: 12) {
                    legend(Color(hex: "#41c6ff"), "eaten"); if target != nil { legend(.white.opacity(0.5), "target") }
                    if period <= 2, store.profile.bmr != nil { legend(Color(hex: "#ff3547"), "burned") }
                }
            }
            // Macros: each against its ideal band, with the deviation from the middle of the band.
            macroChart("Protein", values: points.map { ($0, $0.protein) }, band: proteinTarget.map { ($0 * 0.9, $0 * 1.2) }, color: Color(hex: "#41c6ff"))
            macroChart("Carbs", values: points.map { ($0, $0.carbs) }, band: target.map { ($0 * 0.45 / 4, $0 * 0.6 / 4) }, color: Color(hex: "#45e7a4"))
            macroChart("Fat", values: points.map { ($0, $0.fat) }, band: target.map { ($0 * 0.25 / 9, $0 * 0.35 / 9) }, color: Color(hex: "#ffb73e"))
            Picker("List", selection: $weekMetric) { Text("Calories").tag(0); Text("Protein").tag(1); Text("Carbs").tag(2); Text("Fat").tag(3) }.pickerStyle(.segmented)
            VStack(spacing: 0) {
                ForEach(points.reversed()) { point in
                    HStack {
                        Text(rowLabel(point)).font(.subheadline)
                        Spacer()
                        Text(point.loggedDays > 0 ? listValue(point) : "—")
                            .font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(point.loggedDays > 0 ? .white : .secondary)
                    }
                    .padding(.vertical, 10)
                    Divider().overlay(Color.white.opacity(0.08))
                }
            }
            .padding(.horizontal, 14)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private func listValue(_ point: Bucket) -> String {
        switch weekMetric {
        case 1: return "\(Int(point.protein.rounded())) g"
        case 2: return "\(Int(point.carbs.rounded())) g"
        case 3: return "\(Int(point.fat.rounded())) g"
        default: return "\(Int(point.intake.rounded())) kcal"
        }
    }

    /// Burn per day for the visible range (day and week buckets only).
    private var burnedPerDay: [Date: Double] {
        guard period <= 2, store.profile.bmr != nil else { return [:] }
        var out: [Date: Double] = [:]
        for date in (0..<min(rangeDays, 91)).map({ Calendar.current.date(byAdding: .day, value: -$0, to: Calendar.current.startOfDay(for: day))! }) {
            if let burned = store.balance(on: date).burned { out[period == 2 ? Calendar.current.date(from: Calendar.current.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date))! : date, default: 0] += burned / (period == 2 ? 7 : 1) }
        }
        return out
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) { Circle().fill(color).frame(width: 7, height: 7); Text(text).font(.caption2).foregroundStyle(.secondary) }
    }

    /// A macro over the period against its ideal band, with the average and its deviation from the band's middle.
    private func macroChart(_ title: String, values: [(Bucket, Double)], band: (Double, Double)?, color: Color) -> some View {
        let logged = values.filter { $0.0.loggedDays > 0 }
        let weight = logged.reduce(0) { $0 + Double($1.0.loggedDays) }
        let average = weight > 0 ? logged.reduce(0) { $0 + $1.1 * Double($1.0.loggedDays) } / weight : nil
        let middle = band.map { ($0.0 + $0.1) / 2 }
        let deviation: Double? = (average != nil && middle != nil && middle! > 0) ? (average! - middle!) / middle! * 100 : nil
        let inRange = average.flatMap { avg in band.map { avg >= $0.0 && avg <= $0.1 } }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                if let average {
                    Text("\(Int(average.rounded())) g avg").font(.subheadline.weight(.semibold).monospacedDigit())
                    if let deviation {
                        Text(String(format: "%@%.0f%% vs ideal", deviation >= 0 ? "+" : "", deviation)).font(.caption.weight(.semibold))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background((inRange == true ? Color.green : Color.orange).opacity(0.25), in: Capsule())
                            .foregroundStyle(inRange == true ? Color.green : Color.orange)
                    }
                } else {
                    Text("No data").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Chart {
                if let band {
                    RectangleMark(yStart: .value("Low", band.0), yEnd: .value("High", band.1)).foregroundStyle(color.opacity(0.14))
                }
                ForEach(values, id: \.0.id) { item in
                    if item.0.loggedDays > 0 {
                        LineMark(x: .value("When", item.0.label), y: .value("g", item.1)).foregroundStyle(color).interpolationMethod(.monotone)
                        PointMark(x: .value("When", item.0.label), y: .value("g", item.1))
                            .foregroundStyle(band.map { item.1 >= $0.0 && item.1 <= $0.1 ? Color.green : Color.orange } ?? color)
                            .symbolSize(period == 2 ? 14 : 28)
                    }
                }
                if let middle {
                    RuleMark(y: .value("Ideal", middle)).foregroundStyle(color.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }
            }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: period == 2 ? 6 : period == 3 ? 7 : 12)) { _ in AxisValueLabel() } }
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
            .frame(height: 120)
            if band == nil { Text("Add body details for the ideal range.").font(.caption2).foregroundStyle(.secondary) }
        }
        .padding(12)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }

    private func rowLabel(_ point: Bucket) -> String {
        switch period {
        case 3: return "Week of " + point.start.formatted(.dateTime.day().month(.abbreviated))
        case 4: return point.start.formatted(.dateTime.month(.wide).year())
        default: return point.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
    }
}
