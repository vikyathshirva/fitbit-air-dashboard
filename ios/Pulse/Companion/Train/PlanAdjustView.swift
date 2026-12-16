import SwiftUI

/// Ask for changes to the plan; the reply is a list of edits applied to a
/// copy and shown before you accept.
struct PlanAdjustView: View {
    @EnvironmentObject private var plans: PlanStore
    @EnvironmentObject private var session: CompanionSession
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var working = false
    @State private var outcome: PlanEditor.Outcome?
    @State private var summary = ""
    @State private var error: String?
    @State private var usage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What should change? e.g. last week felt too hard, or add a core day", text: $note, axis: .vertical).lineLimit(2...5)
                    Button {
                        Task { await adjust() }
                    } label: {
                        HStack { if working { ProgressView().padding(.trailing, 6) }; Text(working ? "Reviewing last week…" : "Suggest changes") }
                    }
                    .disabled(working)
                } header: { Text("Adjust the plan").textCase(nil) } footer: {
                    Text("Last week's sets, peak heart rates and rest-to-ready times go with the request. Only the listed edits are applied; the rest of the plan stays as it is.")
                }
                if let error { Section { Text(error).foregroundStyle(.orange) } }
                if let outcome {
                    Section {
                        Text(summary).font(.subheadline)
                        ForEach(outcome.applied, id: \.self) { Label($0, systemImage: "checkmark").font(.footnote) }
                        ForEach(outcome.skipped, id: \.self) { Label($0, systemImage: "xmark").font(.footnote).foregroundStyle(.secondary) }
                        if let usage { Text(usage).font(.caption2).foregroundStyle(.secondary) }
                        Button("Apply as the new plan") {
                            plans.adopt(outcome.plan, prompt: (plans.activePlan?.sourcePrompt ?? "") + " · adjusted: " + note)
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent).tint(Color(hex: "#0a84ff"))
                        .disabled(outcome.applied.isEmpty)
                    } header: { Text("Proposed edits").textCase(nil) }
                }
            }
            .navigationTitle("Adjust plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }

    private func adjust() async {
        guard let plan = plans.activePlan?.plan else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            let (reply, spent) = try await session.adjustPlan(note: note, plan: plan, performance: plans.weekPerformance())
            outcome = PlanEditor.apply(reply.edits, to: plan)
            summary = reply.summary
            usage = ChatEntryView.caption(ChatEntry.Usage(inputTokens: spent.inputTokens, outputTokens: spent.outputTokens, costUSD: spent.costUSD, seconds: 0))
        } catch {
            self.error = error.localizedDescription
        }
    }
}
