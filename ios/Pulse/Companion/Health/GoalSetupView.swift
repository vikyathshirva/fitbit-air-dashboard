import SwiftUI

/// First-run question, and the place to change the goal later: pick or type
/// a goal, a deadline, current and target weight. Then offer a plan.
struct GoalSetupView: View {
    @EnvironmentObject private var store: FoodStore
    @EnvironmentObject private var model: HealthModel
    @Environment(\.dismiss) private var dismiss
    var onPlan: ((String) -> Void)?
    var initialText: String?
    @State private var kind: Goal.Kind = .cut
    @State private var text = ""
    @State private var deadline = Calendar.current.date(byAdding: .weekOfYear, value: 12, to: .now)!
    @State private var weight = ""
    @State private var target = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("What are you working towards?").font(.title3.weight(.bold))
                    Text("Pick one or write your own. The coach, the targets and the plan all follow this until you change it here.").font(.footnote).foregroundStyle(.secondary)
                    ForEach(Goal.examples, id: \.1) { example in
                        Button {
                            kind = example.0
                            text = example.1
                        } label: {
                            HStack {
                                Text(example.1)
                                Spacer()
                                if text == example.1 { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(hex: "#0a84ff")) }
                            }
                        }
                        .foregroundStyle(.white)
                    }
                    TextField("Or in your own words…", text: $text, axis: .vertical)
                        .onChange(of: text) { _, value in if !Goal.examples.contains(where: { $0.1 == value }) { kind = guessKind(value) } }
                }
                Section {
                    DatePicker("Deadline", selection: $deadline, in: Date()..., displayedComponents: .date)
                    HStack { Text("Current weight"); Spacer(); TextField("—", text: $weight).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90); Text("kg").foregroundStyle(.secondary) }
                    HStack { Text("Target weight"); Spacer(); TextField("optional", text: $target).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90); Text("kg").foregroundStyle(.secondary) }
                } header: { Text("By when").textCase(nil) } footer: {
                    Text("Progress is measured against the deadline and, with a target, against your weight. Kind: \(kind.title). Suggested \(Int(kind.offset)) kcal/day and \(String(format: "%.1f", kind.proteinPerKg)) g protein per kg; change both in settings.")
                }
                if Goal.load() != nil {
                    Section { Button("Clear goal", role: .destructive) { Goal.clear(); model.objectWillChange.send(); dismiss() } }
                }
            }
            .navigationTitle("Your goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Not now") { UserDefaults.standard.set(true, forKey: "companion.goalPrompted"); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Menu {
                        Button("Save and create a plan") { save(); let goalText = text; dismiss(); onPlan?(goalText) }
                        Button("Save only") { save(); dismiss() }
                    } label: { Text("Save") }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                if let initialText, !initialText.isEmpty {
                    text = initialText
                    kind = guessKind(initialText)
                    if let goal = Goal.load() { deadline = goal.deadline; weight = goal.startWeightKg.map { String(format: "%g", $0) } ?? ""; target = goal.targetWeightKg.map { String(format: "%g", $0) } ?? "" }
                } else if let goal = Goal.load() {
                    kind = goal.kind; text = goal.text; deadline = goal.deadline
                    weight = goal.startWeightKg.map { String(format: "%g", $0) } ?? ""
                    target = goal.targetWeightKg.map { String(format: "%g", $0) } ?? ""
                } else if let kg = store.profile.kg {
                    weight = String(format: "%g", kg)
                }
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(Goal.load() == nil)
    }

    private func guessKind(_ value: String) -> Goal.Kind {
        let lower = value.lowercased()
        if lower.contains("abs") || lower.contains("six pack") { return .abs }
        if lower.contains("muscle") || lower.contains("bulk") || lower.contains("gain") { return .gain }
        if lower.contains("cut") || lower.contains("lose") || lower.contains("fat") { return .cut }
        if lower.contains("run") || lower.contains("walk") || lower.contains("fitter") || lower.contains("endurance") { return .endurance }
        if lower.contains("maintain") || lower.contains("hold") { return .maintain }
        return .custom
    }

    private func save() {
        let current = Double(weight.replacingOccurrences(of: ",", with: "."))
        let existing = Goal.load()
        let goal = Goal(kind: kind, text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                        startDate: existing?.text == text ? existing!.startDate : .now, deadline: deadline,
                        startWeightKg: existing?.text == text ? (existing!.startWeightKg ?? current) : current,
                        targetWeightKg: Double(target.replacingOccurrences(of: ",", with: ".")))
        goal.save()
        if existing?.kind != kind {
            store.profile.goalOffset = kind.offset
            store.profile.proteinPerKg = kind.proteinPerKg
        }
        if let current { store.profile.kg = current; model.logWeight(current) }
        UserDefaults.standard.set(true, forKey: "companion.goalPrompted")
        model.objectWillChange.send()
    }
}
