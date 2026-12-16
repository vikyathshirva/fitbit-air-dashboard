import SwiftUI

/// Today: eaten, burned, balance, remaining, macros, and the meals.
struct DayView: View {
    @EnvironmentObject private var store: FoodStore
    @Environment(\.dismiss) private var dismiss
    @State private var day = Date()
    @State private var showProfile = false

    var body: some View {
        let balance = store.balance(on: day)
        let meals = store.meals(on: day)
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(Int(balance.intake.rounded()))").font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                            Text("kcal eaten").foregroundStyle(.secondary)
                            Spacer()
                            if let remaining = balance.remaining {
                                VStack(alignment: .trailing) {
                                    Text(remaining >= 0 ? "\(Int(remaining.rounded())) left" : "\(Int(-remaining.rounded())) over")
                                        .font(.headline.monospacedDigit()).foregroundStyle(remaining >= 0 ? .green : .orange)
                                    Text("of \(Int(balance.target!.rounded())) target").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        if let target = balance.target {
                            ProgressView(value: min(1, balance.intake / max(1, target))).tint(balance.intake > target ? .orange : .green)
                        }
                        HStack(spacing: 16) {
                            macro("Protein", balance.protein, target: balance.proteinTarget, color: Color(hex: "#41c6ff"))
                            macro("Carbs", balance.carbs, target: nil, color: Color(hex: "#45e7a4"))
                            macro("Fat", balance.fat, target: nil, color: Color(hex: "#ffb73e"))
                        }
                    }
                    .padding(.vertical, 6)
                } header: {
                    Text(day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))).textCase(nil)
                }
                Section("Balance") {
                    if let burned = balance.burned {
                        LabeledContent("Burned so far", value: "\(Int(burned.rounded())) kcal")
                        LabeledContent("Resting share", value: "\(Int((balance.restingSoFar ?? 0).rounded())) kcal")
                        LabeledContent("Pulse sessions", value: "\(Int(balance.sessionKcal.rounded())) kcal")
                        LabeledContent(balance.balance! >= 0 ? "Surplus" : "Deficit", value: "\(Int(abs(balance.balance!).rounded())) kcal")
                            .foregroundStyle(balance.balance! >= 0 ? .orange : .green)
                    } else {
                        LabeledContent("Pulse sessions", value: "\(Int(balance.sessionKcal.rounded())) kcal")
                        Button("Add weight, height and age to see your burn and target") { showProfile = true }.font(.footnote)
                    }
                }
                Section("Meals") {
                    if meals.isEmpty { Text("Nothing logged yet.").foregroundStyle(.secondary) }
                    ForEach(meals, id: \.id) { meal in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(meal.kind.capitalized).font(.subheadline.weight(.semibold))
                                Text(meal.loggedAt, style: .time).font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Text("\(Int(meal.kcal.rounded())) kcal").monospacedDigit()
                            }
                            Text(meal.items.sorted { $0.order < $1.order }.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        for offset in offsets {
                            let meal = meals[offset]
                            let ids = meal.healthSampleIds
                            store.delete(meal)
                            Task { await HealthWriter.shared.remove(sampleIds: ids) }
                        }
                    }
                }
                Section {
                    Text("Estimates. Burn is resting energy for the day so far plus the extra energy of Pulse sessions. Steps are added in the next phase.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Today")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack {
                        Button { day = Calendar.current.date(byAdding: .day, value: -1, to: day)! } label: { Image(systemName: "chevron.left") }
                        Button { day = min(Date(), Calendar.current.date(byAdding: .day, value: 1, to: day)!) } label: { Image(systemName: "chevron.right") }
                            .disabled(Calendar.current.isDateInToday(day))
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $showProfile) { CompanionSettingsView() }
        }
        .preferredColorScheme(.dark)
    }

    private func macro(_ title: String, _ value: Double, target: Double?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text("\(Int(value.rounded())) g" + (target.map { " / \(Int($0.rounded()))" } ?? "")).font(.subheadline.weight(.semibold).monospacedDigit())
            Capsule().fill(color.opacity(0.25)).frame(height: 4)
                .overlay(alignment: .leading) { Capsule().fill(color).frame(width: target.map { 60 * min(1, value / max(1, $0)) } ?? 60) }
                .frame(width: 60)
        }
    }
}
