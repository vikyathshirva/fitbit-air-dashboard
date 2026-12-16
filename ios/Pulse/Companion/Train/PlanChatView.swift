import SwiftUI

/// A guided conversation for plans: one question at a time with options to
/// tap or words to type, then the plan is created, updated or removed. No
/// AI call until the final step.
struct PlanChatView: View {
    enum Mode { case create, update }

    var mode: Mode = .create
    @EnvironmentObject private var plans: PlanStore
    @EnvironmentObject private var session: CompanionSession
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var store: FoodStore
    @EnvironmentObject private var health: HealthModel
    @Environment(\.dismiss) private var dismiss

    private struct Step {
        var key: String
        var question: String
        var options: [String]
        var allowsText: Bool = true
        var optional: Bool = false
    }

    private struct Line: Identifiable {
        enum Kind { case coach, user }
        let id = UUID()
        var kind: Kind
        var text: String
    }

    @State private var lines: [Line] = []
    @State private var answers: [String: String] = [:]
    @State private var stepIndex = 0
    @State private var text = ""
    @State private var working = false
    @State private var result: PlanResponse?
    @State private var outcome: PlanEditor.Outcome?
    @State private var summary = ""
    @State private var usage: String?
    @State private var error: String?
    @State private var confirmRemove = false
    @FocusState private var focused: Bool

    private var steps: [Step] {
        switch mode {
        case .create:
            return [
                Step(key: "goal", question: "What are you working towards?", options: Goal.examples.map(\.1)),
                Step(key: "deadline", question: "By when?", options: ["4 weeks", "8 weeks", "12 weeks", "6 months", "No deadline"]),
                Step(key: "weight", question: "Your weight now, in kg?", options: ["Skip"], optional: true),
                Step(key: "targetWeight", question: "A target weight, if you have one?", options: ["No target"], optional: true),
                Step(key: "days", question: "How many days a week can you train?", options: ["2", "3", "4", "5", "6"], allowsText: false),
                Step(key: "minutes", question: "How long is a session?", options: ["30 min", "45 min", "60 min", "75 min"], allowsText: false),
                Step(key: "equipment", question: "What do you have?", options: ["Full gym", "Dumbbells and a bench", "Bodyweight only", "Bands", "Kettlebells"]),
                Step(key: "experience", question: "How long have you been training?", options: ["Just starting", "Under a year", "1 to 3 years", "3+ years"], allowsText: false),
                Step(key: "cardio", question: "Any cardio you want in it?", options: ["None", "Walks", "Runs", "Cycling", "Swimming"]),
                Step(key: "notes", question: "Anything to avoid or include? Injuries, favourite lifts, days you can't train.", options: ["Nothing"], optional: true),
            ]
        case .update:
            return [
                Step(key: "change", question: "What should change?", options: ["Too hard", "Too easy", "Less time per session", "Add cardio", "Swap an exercise", "More days", "Fewer days"]),
                Step(key: "detail", question: "Say more if you like: which day or exercise, what felt off.", options: ["That's it"], optional: true),
            ]
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(lines) { line in bubble(line).id(line.id) }
                            if stepIndex < steps.count, result == nil, outcome == nil { optionsRow(steps[stepIndex]) }
                            if working {
                                HStack(spacing: 8) { ProgressView().tint(.secondary); Text(mode == .create ? "Creating the plan…" : "Reviewing the plan…").font(.subheadline).foregroundStyle(.secondary) }
                                    .padding(.horizontal, 14).padding(.vertical, 10).background(Color(white: 0.16), in: Bubble(tail: .left))
                            }
                            if let error { Text(error).font(.caption).foregroundStyle(.orange) }
                            if let result { planCard(result) }
                            if let outcome { editsCard(outcome) }
                        }
                        .padding(12)
                        .padding(.bottom, 8)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: lines.count) { _, _ in if let last = lines.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } } }
                }
                if stepIndex < steps.count, result == nil, outcome == nil, steps[stepIndex].allowsText { composer }
            }
            .background(Color.black)
            .navigationTitle(mode == .create ? "New plan" : "Update plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if mode == .update, plans.activePlan != nil {
                    ToolbarItem(placement: .topBarTrailing) { Button(role: .destructive) { confirmRemove = true } label: { Image(systemName: "trash") } }
                }
            }
            .confirmationDialog("Remove the plan? Logged sets are kept.", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove plan", role: .destructive) { if let plan = plans.activePlan { plans.remove(plan) }; dismiss() }
            }
            .onAppear { if lines.isEmpty { start() } }
        }
        .preferredColorScheme(.dark)
    }

    private func start() {
        switch mode {
        case .create:
            lines.append(Line(kind: .coach, text: "Let's set you up. Where you're heading first, then the training."))
        case .update:
            lines.append(Line(kind: .coach, text: "Let's adjust \(plans.activePlan?.name ?? "the plan"). Last week's sets, peak heart rates and rest times come along with your note."))
        }
        ask()
    }

    private func ask() {
        guard stepIndex < steps.count else { finish(); return }
        lines.append(Line(kind: .coach, text: steps[stepIndex].question))
        focused = steps[stepIndex].allowsText
    }

    private func answer(_ value: String) {
        let step = steps[stepIndex]
        lines.append(Line(kind: .user, text: value))
        if !(step.optional && ["Nothing", "That's it", "Skip", "No target"].contains(value)) { answers[step.key] = value }
        stepIndex += 1
        text = ""
        ask()
    }

    private func finish() {
        focused = false
        switch mode {
        case .create:
            lines.append(Line(kind: .coach, text: "Got it. Building a " + (answers["days"] ?? "") + "-day plan, " + (answers["minutes"] ?? "") + " a session, with " + (answers["equipment"] ?? "what you have").lowercased() + "."))
            Task { await create() }
        case .update:
            lines.append(Line(kind: .coach, text: "On it."))
            Task { await adjust() }
        }
    }

    /// The goal, deadline and weights from the first questions, saved as the one goal.
    private func saveGoal() {
        guard let text = answers["goal"] else { return }
        let kind = Goal.examples.first { $0.1 == text }?.0 ?? guessKind(text)
        var weeks = 12
        switch answers["deadline"] {
        case "4 weeks": weeks = 4
        case "8 weeks": weeks = 8
        case "6 months": weeks = 26
        case "No deadline": weeks = 52
        default: break
        }
        var deadline = Calendar.current.date(byAdding: .weekOfYear, value: weeks, to: .now)!
        if let typed = answers["deadline"], let parsed = PlanChatView.parseDate(typed) { deadline = parsed }
        let current = answers["weight"].flatMap { Double($0.replacingOccurrences(of: ",", with: ".").filter { "0123456789.".contains($0) }) }
        let target = answers["targetWeight"].flatMap { Double($0.replacingOccurrences(of: ",", with: ".").filter { "0123456789.".contains($0) }) }
        let existing = Goal.load()
        let goal = Goal(kind: kind, text: text, startDate: existing?.text == text ? existing!.startDate : .now, deadline: deadline,
                        startWeightKg: existing?.text == text ? (existing!.startWeightKg ?? current) : current, targetWeightKg: target ?? existing?.targetWeightKg)
        goal.save()
        if existing?.kind != kind {
            store.profile.goalOffset = kind.offset
            store.profile.proteinPerKg = kind.proteinPerKg
        }
        if let current { store.profile.kg = current; health.logWeight(current) }
        UserDefaults.standard.set(true, forKey: "companion.goalPrompted")
        health.objectWillChange.send()
    }

    private func guessKind(_ value: String) -> Goal.Kind {
        let lower = value.lowercased()
        if lower.contains("abs") || lower.contains("belly") || lower.contains("six pack") { return .abs }
        if lower.contains("muscle") || lower.contains("bulk") || lower.contains("gain") { return .gain }
        if lower.contains("cut") || lower.contains("lose") || lower.contains("fat") { return .cut }
        if lower.contains("run") || lower.contains("walk") || lower.contains("fitter") || lower.contains("endurance") { return .endurance }
        if lower.contains("maintain") || lower.contains("hold") { return .maintain }
        return .custom
    }

    static func parseDate(_ text: String) -> Date? {
        let formats = ["d MMM yyyy", "d MMMM yyyy", "MMM d yyyy", "MMMM d yyyy", "yyyy-MM-dd", "d/M/yyyy", "d MMM", "d MMMM", "MMMM d", "MMM d"]
        for format in formats {
            let formatter = DateFormatter()
            formatter.dateFormat = format
            formatter.locale = Locale(identifier: "en_US_POSIX")
            if var date = formatter.date(from: text.replacingOccurrences(of: "th", with: "").replacingOccurrences(of: "st", with: "").replacingOccurrences(of: "nd", with: "").replacingOccurrences(of: "rd", with: "")) {
                if !format.contains("yyyy") {
                    var parts = Calendar.current.dateComponents([.month, .day], from: date)
                    parts.year = Calendar.current.component(.year, from: .now)
                    date = Calendar.current.date(from: parts) ?? date
                    if date < .now { parts.year! += 1; date = Calendar.current.date(from: parts) ?? date }
                }
                return date
            }
        }
        return nil
    }

    private func prompt() -> String {
        var parts: [String] = []
        if let goal = answers["goal"] ?? Goal.load()?.text { parts.append("Goal: " + goal) }
        if let deadline = Goal.load()?.deadline { parts.append("Deadline " + deadline.formatted(.dateTime.day().month(.abbreviated).year())) }
        if let focus = answers["focus"] { parts.append("Focus: " + focus) }
        if let days = answers["days"] { parts.append(days + " days a week") }
        if let minutes = answers["minutes"] { parts.append(minutes + " per session") }
        if let equipment = answers["equipment"] { parts.append("Equipment: " + equipment) }
        if let experience = answers["experience"] { parts.append("Experience: " + experience) }
        if let cardio = answers["cardio"], cardio != "None" { parts.append("Include cardio: " + cardio) }
        if let notes = answers["notes"] { parts.append("Notes: " + notes) }
        return parts.joined(separator: ". ") + "."
    }

    private func create() async {
        working = true
        error = nil
        defer { working = false }
        saveGoal()
        do {
            let (plan, spent) = try await session.createPlan(prompt())
            result = plan
            usage = ChatEntryView.caption(ChatEntry.Usage(inputTokens: spent.inputTokens, outputTokens: spent.outputTokens, costUSD: spent.costUSD, seconds: 0))
            lines.append(Line(kind: .coach, text: plan.rationale ?? "Here's the plan."))
        } catch {
            self.error = error.localizedDescription
            lines.append(Line(kind: .coach, text: "That didn't come through. Tap Retry to try again."))
        }
    }

    private func adjust() async {
        guard let plan = plans.activePlan?.plan else { error = "No active plan."; return }
        working = true
        error = nil
        defer { working = false }
        let note = [answers["change"], answers["detail"]].compactMap { $0 }.joined(separator: ". ")
        do {
            let (reply, spent) = try await session.adjustPlan(note: note, plan: plan, performance: plans.weekPerformance())
            outcome = PlanEditor.apply(reply.edits, to: plan)
            summary = reply.summary
            usage = ChatEntryView.caption(ChatEntry.Usage(inputTokens: spent.inputTokens, outputTokens: spent.outputTokens, costUSD: spent.costUSD, seconds: 0))
            lines.append(Line(kind: .coach, text: reply.summary))
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: Pieces

    private func bubble(_ line: Line) -> some View {
        HStack {
            if line.kind == .user { Spacer(minLength: 60) }
            Text(line.text)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(line.kind == .user ? Color(hex: "#0a84ff") : Color(white: 0.16), in: Bubble(tail: line.kind == .user ? .right : .left))
                .foregroundStyle(.white)
            if line.kind == .coach { Spacer(minLength: 60) }
        }
    }

    private func optionsRow(_ step: Step) -> some View {
        FlowChips(items: step.options) { option in answer(option) }
    }

    private var composer: some View {
        HStack(spacing: 8) {
            TextField("Or in your own words…", text: $text, axis: .vertical)
                .lineLimit(1...4)
                .focused($focused)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
            Button { let value = text.trimmingCharacters(in: .whitespacesAndNewlines); if !value.isEmpty { answer(value) } } label: {
                Image(systemName: "arrow.up").font(.body.weight(.bold)).frame(width: 32, height: 32)
                    .background(text.trimmingCharacters(in: .whitespaces).isEmpty ? Color.white.opacity(0.18) : Color(hex: "#0a84ff"), in: Circle()).foregroundStyle(.white)
            }
            .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(12)
        .background(Color.black)
    }

    private func planCard(_ plan: PlanResponse) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(plan.name).font(.headline)
            ForEach(plan.weeks.first?.days ?? [], id: \.weekday) { day in
                VStack(alignment: .leading, spacing: 2) {
                    Text(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"][max(0, min(6, day.weekday - 1))] + " · " + day.focus).font(.subheadline.weight(.semibold))
                    ForEach(day.exercises, id: \.name) { exercise in
                        Text("\(exercise.name) · \(exercise.sets.count) × \(exercise.sets.first?.label ?? "—")" + (exercise.sets.first?.rest_s.map { " · rest \($0)s" } ?? "")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if plan.weeks.count > 1 { Text("\(plan.weeks.count) weeks").font(.caption2).foregroundStyle(.secondary) }
            if let usage { Text(usage).font(.caption2).foregroundStyle(.secondary) }
            HStack {
                Button("Use this plan") { plans.adopt(plan, prompt: prompt()); dismiss() }.buttonStyle(.borderedProminent).tint(Color(hex: "#0a84ff"))
                Button("Try again") { result = nil; Task { await create() } }.font(.subheadline)
            }
        }
        .padding(14)
        .background(Color(white: 0.16), in: RoundedRectangle(cornerRadius: 16))
    }

    private func editsCard(_ outcome: PlanEditor.Outcome) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(outcome.applied, id: \.self) { Label($0, systemImage: "checkmark").font(.footnote) }
            ForEach(outcome.skipped, id: \.self) { Label($0, systemImage: "xmark").font(.footnote).foregroundStyle(.secondary) }
            if let usage { Text(usage).font(.caption2).foregroundStyle(.secondary) }
            Button("Apply as the new plan") {
                plans.adopt(outcome.plan, prompt: (plans.activePlan?.sourcePrompt ?? "") + " · adjusted: " + (answers["change"] ?? ""))
                dismiss()
            }
            .buttonStyle(.borderedProminent).tint(Color(hex: "#0a84ff")).disabled(outcome.applied.isEmpty)
        }
        .padding(14)
        .background(Color(white: 0.16), in: RoundedRectangle(cornerRadius: 16))
    }
}

/// Wrapping row of tappable option chips, sized by a real flow layout.
struct FlowChips: View {
    let items: [String]
    let action: (String) -> Void

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { item in
                Button { action(item) } label: {
                    Text(item).font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Color(hex: "#0a84ff").opacity(0.22), in: Capsule())
                        .overlay(Capsule().stroke(Color(hex: "#0a84ff").opacity(0.6), lineWidth: 1))
                        .foregroundStyle(.white)
                }
            }
        }
    }
}

/// Lays children out left to right, wrapping to new rows.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > bounds.width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
