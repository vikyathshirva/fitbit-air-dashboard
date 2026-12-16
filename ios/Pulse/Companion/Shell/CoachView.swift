import SwiftUI

/// The Coach tab: where things stand, then the conversation.
struct CoachView: View {
    @EnvironmentObject private var coach: CoachSession
    @EnvironmentObject private var model: HealthModel
    @EnvironmentObject private var plans: PlanStore
    @EnvironmentObject private var store: FoodStore
    @EnvironmentObject private var router: AppRouter
    @State private var visit = 0

    var body: some View {
        FoodChatView(asSheet: false, overview: AnyView(overview), freshStart: true)
            .id(router.tab == 4 ? visit : visit)
            .environmentObject(coach.session)
            .onChange(of: router.tab) { _, tab in if tab == 4 { visit += 1 } }
    }

    private var overview: some View {
        let gtg = model.gtg
        let balance = store.balance()
        let load = model.loadSummary
        return VStack(alignment: .leading, spacing: 10) {
            if let goal = model.goal {
                HStack {
                    Image(systemName: "target").foregroundStyle(Color(hex: "#ff3547"))
                    Text(goal.text).font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(goal.daysLeft) d left").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Button { router.tab = 2 } label: { Label("Set your goal in Health", systemImage: "target").font(.subheadline) }
            }
            if let briefing = model.briefing, Calendar.current.isDateInToday(briefing.at) {
                Text(briefing.headline).font(.headline)
            }
            HStack(spacing: 8) {
                stat("GTG", "\(Int(gtg.score))", gtg.band.rawValue)
                stat("Load", String(format: "%.0f", load.weekTotal), "this week")
                stat("Eaten", "\(Int(balance.intake.rounded()))", balance.remaining.map { "\(Int($0.rounded())) left" } ?? "kcal")
                stat("Sleep", model.sleep.map { "\(Int($0.score))" } ?? "—", "score")
            }
            if let routine = plans.routine() {
                Text("Today: " + routine.day.focus + " · " + routine.exercises.map(\.name).prefix(3).joined(separator: ", ") + (routine.exercises.count > 3 ? "…" : ""))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            } else if plans.activePlan != nil {
                Text("Today: rest day").font(.caption).foregroundStyle(.secondary)
            } else {
                Button { router.tab = 3 } label: { Text("No plan yet · create one in Train").font(.caption) }
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }

    private func stat(_ title: String, _ value: String, _ detail: String) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.bold).monospacedDigit())
            Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}
