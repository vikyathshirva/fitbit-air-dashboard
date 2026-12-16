import Charts
import SwiftUI

/// Weight and water for today, with a month of weight.
struct BodySection: View {
    @EnvironmentObject private var model: HealthModel
    @EnvironmentObject private var store: FoodStore
    @State private var weightText = ""
    @State private var showWeight = false

    var body: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Weight").font(.subheadline)
                    if let (value, date) = model.body.latestWeight() {
                        Text(Calendar.current.isDateInToday(date) ? "Today" : "Last " + date.formatted(.dateTime.day().month(.abbreviated))).font(.caption2).foregroundStyle(.secondary)
                    } else {
                        Text("No weight yet").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let (value, _) = model.body.latestWeight() {
                    Text(String(format: "%.1f kg", value)).font(.subheadline.weight(.semibold).monospacedDigit())
                }
                Button { showWeight = true } label: { Image(systemName: "plus.circle.fill").font(.title3) }.buttonStyle(.plain).foregroundStyle(Color(hex: "#0a84ff"))
            }
            if let change = model.body.weeklyChangeFraction(), let weight = model.body.latestWeight()?.0 {
                NavigationLink { TrendDetailView(config: Trends.weight(model: model)) } label: {
                    LabeledContent("Trend", value: String(format: "%@%.2f kg/week (%@%.1f%%)", change >= 0 ? "+" : "", change * weight, change >= 0 ? "+" : "", change * 100))
                }
            }
            let weights = (0..<28).reversed().map { offset -> (Date, Double?) in
                let date = Calendar.current.date(byAdding: .day, value: -offset, to: .now)!
                return (date, model.body.weight(on: date))
            }
            if weights.filter({ $0.1 != nil }).count >= 2 {
                Chart {
                    ForEach(Array(weights.enumerated()), id: \.offset) { _, item in
                        if let value = item.1 {
                            LineMark(x: .value("Day", item.0), y: .value("kg", value)).foregroundStyle(Color(hex: "#41c6ff")).interpolationMethod(.monotone)
                            PointMark(x: .value("Day", item.0), y: .value("kg", value)).foregroundStyle(Color(hex: "#41c6ff")).symbolSize(12)
                        }
                    }
                    if let target = model.goal?.targetWeightKg {
                        RuleMark(y: .value("Target", target)).foregroundStyle(.green.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            .annotation(position: .top, alignment: .trailing) { Text("target").font(.caption2).foregroundStyle(.secondary) }
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
                .frame(height: 120)
            }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Water").font(.subheadline)
                    Text("Target \(Int(model.waterTargetMl)) ml").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(Int(model.body.water(on: .now))) ml").font(.subheadline.weight(.semibold).monospacedDigit())
                Button { model.logWater(ml: -250) } label: { Image(systemName: "minus") }
                    .buttonStyle(.bordered).font(.caption.weight(.semibold))
                    .disabled(model.body.water(on: .now) <= 0)
                ForEach([250, 500], id: \.self) { amount in
                    Button("+\(amount)") { model.logWater(ml: Double(amount)) }
                        .buttonStyle(.bordered).font(.caption.weight(.semibold))
                }
            }
            ProgressView(value: min(1, model.body.water(on: .now) / max(1, model.waterTargetMl))).tint(Color(hex: "#41c6ff"))
        } header: {
            Text("Weight and water").textCase(nil)
        } footer: {
            Text("Both are written to Apple Health when the meal toggle is on. Water counts towards readiness the next morning; a weight trend steeper than 1% a week on a cut lowers it as a sign of under-fuelling.")
        }
        .alert("Today's weight", isPresented: $showWeight) {
            TextField("kg", text: $weightText).keyboardType(.decimalPad)
            Button("Save") { if let value = Double(weightText.replacingOccurrences(of: ",", with: ".")), value > 20, value < 400 { model.logWeight(value); store.profile.kg = value } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Morning, after the bathroom, before breakfast gives the steadiest trend.") }
    }
}
