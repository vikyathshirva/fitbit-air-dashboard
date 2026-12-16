import Charts
import SwiftUI

/// A full-screen trend: week, month, three months or a year of one measure,
/// a headline average with the change against the period before, target
/// bands, and the per-period figures.
struct TrendDetailView: View {
    enum Style { case bars, line }

    struct Config {
        var title: String
        var unit: String
        var format: String = "%.0f"
        var style: Style = .bars
        var color: Color = Color(hex: "#41c6ff")
        var higherIsBetter = true
        var band: (low: Double, high: Double)? = nil
        var bandLabel: String? = nil
        var note: String = ""
        var value: (Date) -> Double?
    }

    let config: Config
    @State private var period = 1            // 0 week, 1 month, 2 three months, 3 year
    @State private var end = Date()

    private var rangeDays: Int { [7, 30, 91, 365][period] }
    private var unitWord: String { period == 2 ? "week" : period == 3 ? "month" : "day" }

    private struct Bucket: Identifiable {
        var start: Date
        var label: String
        var value: Double?
        var days: Int
        var id: Date { start }
    }

    private func buckets(endingAt end: Date, days: Int) -> [Bucket] {
        let calendar = Calendar.current
        let dates = (0..<days).reversed().map { calendar.date(byAdding: .day, value: -$0, to: calendar.startOfDay(for: end))! }
        func key(_ date: Date) -> Date {
            switch period {
            case 2: return calendar.date(from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date))!
            case 3: return calendar.date(from: calendar.dateComponents([.year, .month], from: date))!
            default: return date
            }
        }
        var grouped: [Date: [Date]] = [:]
        for date in dates { grouped[key(date), default: []].append(date) }
        return grouped.keys.sorted().map { start in
            let values = grouped[start]!.compactMap(config.value)
            let label: String
            switch period {
            case 0: label = start.formatted(.dateTime.weekday(.narrow))
            case 1: label = start.formatted(.dateTime.day())
            case 2: label = start.formatted(.dateTime.day().month(.abbreviated))
            default: label = start.formatted(.dateTime.month(.narrow))
            }
            return Bucket(start: start, label: label, value: values.isEmpty ? nil : values.reduce(0, +) / Double(values.count), days: values.count)
        }
    }

    private func average(_ list: [Bucket]) -> Double? {
        let present = list.filter { $0.value != nil }
        let weight = present.reduce(0) { $0 + Double($1.days) }
        guard weight > 0 else { return nil }
        return present.reduce(0) { $0 + $1.value! * Double($1.days) } / weight
    }

    var body: some View {
        let current = buckets(endingAt: end, days: rangeDays)
        let previous = buckets(endingAt: Calendar.current.date(byAdding: .day, value: -rangeDays, to: end)!, days: rangeDays)
        let avg = average(current), prior = average(previous)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Picker("Period", selection: $period) { Text("W").tag(0); Text("M").tag(1); Text("3M").tag(2); Text("Y").tag(3) }.pickerStyle(.segmented)
                HStack {
                    Text(rangeLabel).font(.headline)
                    Spacer()
                    Button { end = Calendar.current.date(byAdding: .day, value: -rangeDays, to: end)! } label: { Image(systemName: "chevron.left").padding(8).background(Color.white.opacity(0.08), in: Circle()) }
                    Button { end = min(Date(), Calendar.current.date(byAdding: .day, value: rangeDays, to: end)!) } label: { Image(systemName: "chevron.right").padding(8).background(Color.white.opacity(0.08), in: Circle()) }
                        .disabled(Calendar.current.isDateInToday(end))
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(avg.map { String(format: config.format, $0) } ?? "No data").font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                        if avg != nil { Text(config.unit + " per day (avg)").font(.subheadline).foregroundStyle(.secondary) }
                    }
                    if let avg, let prior, prior != 0 {
                        let delta = avg - prior
                        let better = (delta >= 0) == config.higherIsBetter
                        Text(String(format: "%@%@ %@ vs the previous %d days", delta >= 0 ? "+" : "", String(format: config.format, delta), config.unit, rangeDays))
                            .font(.subheadline).foregroundStyle(abs(delta) < 1e-9 ? Color.secondary : better ? Color.green : Color.orange)
                    }
                    if let band = config.band, let avg {
                        Text(avg < band.low ? "Below your range" : avg > band.high ? "Above your range" : "In your range").font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background((avg < band.low || avg > band.high ? Color.orange : Color.green).opacity(0.25), in: Capsule())
                            .foregroundStyle(avg < band.low || avg > band.high ? Color.orange : Color.green)
                    }
                }
                Chart {
                    ForEach(current) { bucket in
                        if let value = bucket.value {
                            if config.style == .bars {
                                BarMark(x: .value("When", bucket.label), y: .value(config.unit, value))
                                    .foregroundStyle(LinearGradient(colors: [config.color, config.color.opacity(0.45)], startPoint: .top, endPoint: .bottom))
                                    .cornerRadius(period == 1 ? 3 : 8)
                            } else {
                                LineMark(x: .value("When", bucket.label), y: .value(config.unit, value)).foregroundStyle(config.color).interpolationMethod(.monotone)
                                AreaMark(x: .value("When", bucket.label), y: .value(config.unit, value))
                                    .foregroundStyle(LinearGradient(colors: [config.color.opacity(0.3), .clear], startPoint: .top, endPoint: .bottom)).interpolationMethod(.monotone)
                                PointMark(x: .value("When", bucket.label), y: .value(config.unit, value)).foregroundStyle(config.color).symbolSize(period == 1 ? 14 : 30)
                            }
                        }
                    }
                    if let band = config.band {
                        RectangleMark(yStart: .value("Low", band.low), yEnd: .value("High", band.high)).foregroundStyle(Color.green.opacity(0.12))
                            .annotation(position: .top, alignment: .trailing) { Text(config.bandLabel ?? "target").font(.caption2).foregroundStyle(.secondary) }
                    }
                }
                .chartYScale(domain: config.style == .line ? .automatic(includesZero: false) : .automatic)
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: period == 1 ? 6 : period == 2 ? 7 : 12)) { _ in AxisValueLabel() } }
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) }
                .frame(height: 240)
                Text(coverageText(current)).font(.caption2).foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    ForEach(current.reversed()) { bucket in
                        HStack {
                            Text(rowLabel(bucket)).font(.subheadline)
                            Spacer()
                            Text(valueText(bucket))
                                .font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(bucket.value == nil ? Color.secondary : Color.white)
                        }
                        .padding(.vertical, 10)
                        Divider().overlay(Color.white.opacity(0.08))
                    }
                }
                .padding(.horizontal, 14)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
            }
            .padding(16)
        }
        .background(Color.black)
        .navigationTitle(config.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func coverageText(_ list: [Bucket]) -> String {
        let present = list.filter { $0.value != nil }.count
        return "\(present) of \(list.count) \(unitWord)s with data. " + config.note
    }

    private func valueText(_ bucket: Bucket) -> String {
        guard let value = bucket.value else { return "—" }
        return String(format: config.format, value) + " " + config.unit
    }

    private var rangeLabel: String {
        let start = Calendar.current.date(byAdding: .day, value: -(rangeDays - 1), to: end)!
        if period == 3 { return start.formatted(.dateTime.month(.abbreviated).year()) + " – " + end.formatted(.dateTime.month(.abbreviated).year()) }
        return start.formatted(.dateTime.day().month(.abbreviated)) + " – " + end.formatted(.dateTime.day().month(.abbreviated))
    }

    private func rowLabel(_ bucket: Bucket) -> String {
        switch period {
        case 2: return "Week of " + bucket.start.formatted(.dateTime.day().month(.abbreviated))
        case 3: return bucket.start.formatted(.dateTime.month(.wide).year())
        default: return bucket.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
    }
}

/// Ready-made configurations for the Health and Food screens.
enum Trends {
    @MainActor
    static func health(_ metric: HealthStore.Metric, store: HealthStore, profile: ProfileExtra) -> TrendDetailView.Config {
        // A snapshot of the cache, so the closures stay off the main actor.
        let days = store.cache.days
        func read(_ which: HealthStore.Metric) -> (Date) -> Double? { { days[HealthStore.dayKey($0)]?[which] } }
        switch metric {
        case .hrv:
            return .init(title: "HRV", unit: "ms", style: .line, color: Color(hex: "#41c6ff"), note: "SDNN as written to Apple Health. Compare against your own baseline, not other people.", value: read(.hrv))
        case .restingHR:
            return .init(title: "Resting heart rate", unit: "bpm", style: .line, color: Color(hex: "#ff3547"), higherIsBetter: false, note: "Lower and steadier usually means better recovery.", value: read(.restingHR))
        case .steps:
            return .init(title: "Steps", unit: "steps", color: Color(hex: "#45e7a4"), band: (8000, 12000), bandLabel: "8–12k", note: "", value: read(.steps))
        case .sleepAsleep:
            return .init(title: "Sleep", unit: "h", format: "%.1f", color: Color(hex: "#8b7cf6"), band: (profile.sleepNeedHours - 0.5, profile.sleepNeedHours + 1), bandLabel: "need",
                         note: "Time asleep per night.", value: { read(.sleepAsleep)($0).map { $0 / 3600 } })
        case .activeEnergy:
            return .init(title: "Active energy", unit: "kcal", color: Color(hex: "#ffb73e"), note: "", value: read(.activeEnergy))
        case .spo2:
            return .init(title: "Blood oxygen", unit: "%", format: "%.1f", style: .line, color: Color(hex: "#41c6ff"), band: (95, 100), bandLabel: "normal", note: "", value: { read(.spo2)($0).map { $0 * 100 } })
        case .respiratoryRate:
            return .init(title: "Respiratory rate", unit: "/min", format: "%.1f", style: .line, color: Color(hex: "#45e7a4"), higherIsBetter: false, note: "", value: read(.respiratoryRate))
        case .bodyTemperature:
            return .init(title: "Body temperature", unit: "°C", format: "%.2f", style: .line, color: Color(hex: "#ffb73e"), note: "", value: read(.bodyTemperature))
        case .vo2Max:
            return .init(title: "Cardio fitness", unit: "VO₂max", format: "%.1f", style: .line, color: Color(hex: "#45e7a4"), note: "", value: read(.vo2Max))
        default:
            return .init(title: metric.title, unit: "", value: read(metric))
        }
    }

    @MainActor
    static func load(model: HealthModel) -> TrendDetailView.Config {
        let sessions = model.sessions
        return .init(title: "Training load", unit: "pts", format: "%.1f", color: Color(hex: "#ff3547"),
                     note: "Edwards points from Pulse sessions, or zone minutes when no maximum is set.") { day in
            let total = sessions.filter { Calendar.current.isDate($0.endedDate, inSameDayAs: day) }.reduce(0) { $0 + TrainingMetrics.load(of: $1) }
            return total > 0 ? total : (day < Calendar.current.startOfDay(for: .now) ? 0 : nil)
        }
    }

    @MainActor
    static func macro(_ which: String, store: FoodStore) -> TrendDetailView.Config {
        let profile = store.profile
        let colour: Color = which == "protein" ? Color(hex: "#41c6ff") : which == "carbs" ? Color(hex: "#45e7a4") : which == "fat" ? Color(hex: "#ffb73e") : Color(hex: "#ff3547")
        var band: (Double, Double)?
        if which == "protein", let target = profile.proteinTarget { band = (target * 0.9, target * 1.2) }
        if which == "carbs", let target = profile.kcalTarget { band = (target * 0.45 / 4, target * 0.6 / 4) }
        if which == "fat", let target = profile.kcalTarget { band = (target * 0.25 / 9, target * 0.35 / 9) }
        if which == "intake", let target = profile.kcalTarget { band = (target - 150, target + 150) }
        let title = which == "intake" ? "Calories" : which.capitalized
        let unit = which == "intake" ? "kcal" : "g"
        let totals = store.dailyTotals(from: Calendar.current.date(byAdding: .day, value: -800, to: .now)!, to: .now)
        return .init(title: title, unit: unit, color: colour, band: band, bandLabel: "range", note: "Averages count only days with meals logged.") { day in
            guard let total = totals[Meal.dayKey(day)] else { return nil }
            switch which {
            case "protein": return total.protein
            case "carbs": return total.carbs
            case "fat": return total.fat
            default: return total.intake
            }
        }
    }

    @MainActor
    static func weight(model: HealthModel) -> TrendDetailView.Config {
        let body = model.body
        return .init(title: "Weight", unit: "kg", format: "%.1f", style: .line, color: Color(hex: "#41c6ff"), higherIsBetter: model.goal?.kind == .gain,
                     band: model.goal?.targetWeightKg.map { ($0 - 0.5, $0 + 0.5) }, bandLabel: "target", note: "") { body.weight(on: $0) }
    }
}
