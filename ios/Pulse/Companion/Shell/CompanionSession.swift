import Foundation
import SwiftUI

/// The chat transcript and the request pipeline: classify, build, send,
/// validate, render a card; log a card into the store on request.
@MainActor
final class CompanionSession: ObservableObject {
    enum Scope: String { case food, coach }

    let scope: Scope
    @Published private(set) var entries: [ChatEntry] = []
    @Published private(set) var busy = false
    /// Set from a meal slot's Log button; the next logged card takes this kind.
    @Published var pendingKind: String?
    let log = PromptLog()
    private let store: FoodStore
    private(set) var provider: AIProvider
    /// Set by the root once the other stores exist; the context reads them live.
    var health: HealthModel?
    var plans: PlanStore?
    /// Set by the monitor: writes rest-timer fields into the web profile.
    var webProfileUpdater: (([String: Any]) -> Void)?

    private var file: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(scope == .food ? "companion-chat.json" : "coach-chat.json")
    }

    init(store: FoodStore, provider: AIProvider, scope: Scope = .food) {
        self.store = store
        self.provider = provider
        self.scope = scope
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([ChatEntry].self, from: data) {
            // Requests interrupted by a quit are shown as failures, never as still working.
            entries = saved.map { entry in
                if case .working = entry.content { var copy = entry; copy.content = .failure("The app closed before the reply arrived."); return copy }
                return entry
            }
        }
    }

    private func persist() {
        let recent = Array(entries.suffix(400))
        if let data = try? JSONEncoder().encode(recent) { try? data.write(to: file, options: .atomic) }
    }

    /// Days that have messages, newest first, with counts.
    var days: [(date: Date, count: Int, first: UUID)] {
        var seen: [String: (Date, Int, UUID)] = [:]
        for entry in entries {
            let key = Meal.dayKey(entry.at)
            if let existing = seen[key] { seen[key] = (existing.0, existing.1 + 1, existing.2) } else { seen[key] = (entry.at, 1, entry.id) }
        }
        return seen.values.sorted { $0.0 > $1.0 }.map { (date: $0.0, count: $0.1, first: $0.2) }
    }

    func startsDay(_ entry: ChatEntry) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return false }
        return index == 0 || !Calendar.current.isDate(entries[index - 1].at, inSameDayAs: entry.at)
    }

    /// Applies the edits a coach reply proposed and records that on the entry.
    func applyPlanEdits(entry: ChatEntry) -> String? {
        guard let plans, let record = plans.activePlan, let plan = record.plan,
              let index = entries.firstIndex(where: { $0.id == entry.id }), case .answer(let answer) = entries[index].content,
              let edits = answer.plan_edits, !edits.isEmpty else { return "No active plan to change." }
        let outcome = PlanEditor.apply(edits, to: plan)
        guard !outcome.applied.isEmpty else { return "None of the edits matched the plan: " + outcome.skipped.joined(separator: "; ") }
        plans.adopt(outcome.plan, prompt: record.sourcePrompt + " · coach: " + (answer.plan_note ?? "edits"))
        entries[index].planApplied = true
        persist()
        return nil
    }

    func clearHistory() {
        entries.removeAll()
        persist()
    }

    func use(_ provider: AIProvider) { self.provider = provider }

    /// The shared context every template receives.
    func context() -> CompanionContext {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE HH:mm"
        // The coach keeps more of the thread than the food logger: the last 14
        // turns with the reasoning, so a follow-up lands on what was just said.
        let keep = scope == .coach ? 14 : 8
        let turns: [String] = entries.suffix(keep).compactMap { entry in
            switch entry.content {
            case .user(let text, _): return text.isEmpty ? nil : "user: " + String(text.prefix(240))
            case .food(let response, let logged): return "assistant: " + (logged ? "logged " : "suggested ") + response.items.map { "\($0.name) \(Int($0.kcal)) kcal" }.joined(separator: ", ")
            case .answer(let answer):
                var line = "assistant: " + String((answer.headline ?? "").prefix(240))
                if scope == .coach, let points = answer.points, !points.isEmpty { line += " | " + points.prefix(3).joined(separator: " | ").prefix(300) }
                if answer.plan_edits?.isEmpty == false { line += entry.planApplied == true ? " [plan edits applied]" : " [plan edits proposed, not applied]" }
                if answer.settings?.isEmpty == false { line += entry.settingsApplied == true ? " [settings applied]" : " [settings proposed, not applied]" }
                return line
            case .plan(let plan, let adopted): return "assistant: " + (adopted ? "plan adopted: " : "plan proposed: ") + plan.name
            default: return nil
            }
        }
        // Earlier days, compressed, so "what did we agree on Wednesday" has something to land on.
        let recentIds = Set(entries.suffix(keep).map(\.id))
        let cutoff = Calendar.current.date(byAdding: .day, value: scope == .coach ? -21 : -7, to: .now)!
        let formatter2 = DateFormatter()
        formatter2.dateFormat = "EEE d MMM"
        var digest: [String] = []
        for entry in entries where entry.at >= cutoff && !recentIds.contains(entry.id) {
            let day = formatter2.string(from: entry.at)
            switch entry.content {
            case .user(let text, _) where !text.isEmpty: digest.append(day + " · user: " + String(text.prefix(90)))
            case .answer(let answer): if let headline = answer.headline { digest.append(day + " · coach: " + String(headline.prefix(90)) + (answer.plan_edits?.isEmpty == false ? " [proposed plan edits]" : "") + (answer.settings?.isEmpty == false ? (entry.settingsApplied == true ? " [settings applied]" : " [proposed settings]") : "")) }
            case .food(let response, true): digest.append(day + " · logged: " + response.items.map(\.name).prefix(3).joined(separator: ", "))
            case .plan(let plan, let adopted): digest.append(day + " · plan \(adopted ? "adopted" : "proposed"): " + plan.name)
            default: break
            }
        }
        let allTurns = Array(digest.suffix(scope == .coach ? 40 : 24)) + turns
        return CompanionContext(profile: store.profile, intake: store.balance(), gtg: health?.gtg, sleep: health?.sleep, load: health?.loadSummary,
                                sessions: SessionSummary.load().sorted { $0.ended > $1.ended }, plan: plans?.activePlan?.plan, routine: plans?.routine()?.day,
                                recentTurns: allTurns, localTime: formatter.string(from: .now), goal: Goal.load(),
                                currentWeightKg: health?.body.latestWeight()?.0 ?? store.profile.kg,
                                weeklyWeightChange: health?.body.weeklyChangeFraction(), waterTodayMl: health?.body.water(on: .now),
                                briefing: health?.briefing.map { $0.headline + " " + $0.points.joined(separator: " ") }, fullPlan: scope == .coach)
    }

    func adjustPlan(note: String, plan: PlanResponse, performance: [[String: Any]]) async throws -> (PlanAdjustResponse, AIReply) {
        let rid = PromptFactory.newRid()
        let prompt = PromptFactory.planAdjustPrompt(rid: rid, context: context(), plan: plan, performance: performance, note: note)
        let (reply, usage) = try await PromptFactory.request(prompt, rid: rid, intent: .planAdjust, provider: provider, log: log, as: PlanAdjustResponse.self)
        return (reply, usage)
    }

    /// Today's briefing against the plan and vitals.
    func briefing() async throws -> (AnswerResponse, AIReply) {
        let rid = PromptFactory.newRid()
        let prompt = PromptFactory.briefingPrompt(rid: rid, context: context())
        let (answer, usage) = try await PromptFactory.request(prompt, rid: rid, intent: .question, provider: provider, log: log, as: AnswerResponse.self)
        return (answer, usage)
    }

    /// Step-by-step form cues for an exercise the library doesn't know.
    func describeExercise(_ name: String) async throws -> (AnswerResponse, AIReply) {
        let rid = PromptFactory.newRid()
        let prompt = PromptFactory.questionPrompt(rid: rid, context: context(), text: "How do I perform \(name) with good form? Reply with the exercise name as the headline and 4 to 6 numbered steps as points, one cue each, no safety disclaimer.")
        return try await PromptFactory.request(prompt, rid: rid, intent: .question, provider: provider, log: log, as: AnswerResponse.self)
    }

    func createPlan(_ text: String) async throws -> (PlanResponse, AIReply) {
        let rid = PromptFactory.newRid()
        let prompt = PromptFactory.planPrompt(rid: rid, context: context(), text: text)
        let (plan, usage) = try await PromptFactory.request(prompt, rid: rid, intent: .planCreate, provider: provider, log: log, as: PlanResponse.self)
        return (plan, usage)
    }

    func send(_ text: String, attachments: [Attachment]) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        entries.append(ChatEntry(content: .user(text: text, attachments: attachments.map(\.label))))
        persist()
        let workingIndex = entries.count
        entries.append(ChatEntry(content: .working(attachments.isEmpty ? "Sending to the AI…" : "Reading the attachment…")))
        var attachmentText = ""
        for attachment in attachments {
            let extracted = await attachment.extractText()
            if !extracted.isEmpty { attachmentText += (attachmentText.isEmpty ? "" : "\n\n") + extracted }
        }
        let hasPhotoWithoutText = attachments.contains { if case .image = $0 { return true } else { return false } } && attachmentText.isEmpty
        if hasPhotoWithoutText, !provider.acceptsImages {
            replace(at: workingIndex, with: .failure("No readable text in that photo, and the shortcut can't look at images. Describe the food instead, or switch to the API provider in Settings."))
            return
        }
        let images = provider.acceptsImages ? attachments.compactMap(\.jpegData) : []
        let hasDocument = attachments.contains { if case .image = $0 { return false } else { return true } } && !attachmentText.isEmpty
        var intent: Intent = scope == .coach
            ? (PromptFactory.classify(text.isEmpty ? attachmentText : text) == .other ? .other : .question)
            : PromptFactory.classify(text.isEmpty ? attachmentText : text)
        if scope == .coach, intent != .other, PromptFactory.looksLikePlanImport(text, hasDocument: hasDocument) { intent = .planCreate }
        let rid = PromptFactory.newRid()
        entries[workingIndex].rid = rid
        if intent == .other {
            replace(at: workingIndex, with: .referral)
            return
        }
        let doing: String
        switch intent {
        case .planCreate: doing = hasDocument ? "Reading your plan and building it…" : "Creating the plan…"
        case .planAdjust: doing = "Reviewing last week and adjusting the plan…"
        case .question: doing = scope == .coach ? "Coach is thinking…" : "Asking about the food…"
        default: doing = "Working out the items and nutrition…"
        }
        replace(at: workingIndex, with: .working(provider is ShortcutProvider ? "Waiting for the Pulse Ask shortcut…" : doing))
        do {
            switch intent {
            case .planCreate:
                let prompt = PromptFactory.planImportPrompt(rid: rid, context: context(), text: text, attachmentText: attachmentText)
                let (plan, usage) = try await PromptFactory.request(prompt, rid: rid, intent: .planCreate, provider: provider, images: images, log: log, as: PlanResponse.self)
                entries[workingIndex].usage = ChatEntry.Usage(inputTokens: usage.inputTokens, outputTokens: usage.outputTokens, costUSD: usage.costUSD, seconds: Date().timeIntervalSince(entries[workingIndex].at))
                replace(at: workingIndex, with: .plan(plan, adopted: false))
            case .question:
                let prompt = scope == .coach
                    ? PromptFactory.coachPrompt(rid: rid, context: context(), text: text, attachmentText: attachmentText)
                    : PromptFactory.foodQuestionPrompt(rid: rid, context: context(), text: text)
                let (answer, usage) = try await PromptFactory.request(prompt, rid: rid, intent: .question, provider: provider, images: images, log: log, as: AnswerResponse.self)
                entries[workingIndex].usage = ChatEntry.Usage(inputTokens: usage.inputTokens, outputTokens: usage.outputTokens, costUSD: usage.costUSD, seconds: Date().timeIntervalSince(entries[workingIndex].at))
                let offTopic = scope == .food ? "That's one for the Coach tab: this chat is only for what you eat." : "That isn't something Pulse answers; ask about training, food, sleep or recovery."
                replace(at: workingIndex, with: answer.kind == "answer" ? .answer(answer) : answer.kind == "medical-referral" ? .referral : .failure(offTopic))
            default:
                let prompt = PromptFactory.foodPrompt(rid: rid, context: context(), text: text.isEmpty ? "See the attached text." : text, attachmentText: attachmentText)
                let (response, usage) = try await PromptFactory.request(prompt, rid: rid, intent: .food, provider: provider, images: images, log: log, as: FoodLogResponse.self)
                entries[workingIndex].usage = ChatEntry.Usage(inputTokens: usage.inputTokens, outputTokens: usage.outputTokens, costUSD: usage.costUSD, seconds: Date().timeIntervalSince(entries[workingIndex].at))
                if response.kind == "medical-referral" {
                    replace(at: workingIndex, with: .referral)
                } else {
                    // Logged straight away; the card stays editable and the Food screen can fix it later.
                    replace(at: workingIndex, with: .food(response, logged: false))
                    if !response.items.isEmpty { log(entry: entries[workingIndex], response: response) }
                }
            }
        } catch {
            replace(at: workingIndex, with: .failure(error.localizedDescription))
        }
    }

    func log(entry: ChatEntry, response: FoodLogResponse) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        var sourceText = ""
        if index > 0, case .user(let text, _) = entries[index - 1].content { sourceText = text }
        var saved = response
        if let pendingKind { saved.mealKind = pendingKind }
        pendingKind = nil
        let meal = store.log(saved, sourceText: sourceText, attachmentNote: nil, provider: provider.name)
        entries[index].content = .food(response, logged: true)
        persist()
        Task {
            let ids = await HealthWriter.shared.write(meal)
            if !ids.isEmpty {
                meal.healthSampleIds = ids
                store.touch()
            }
        }
    }

    /// An edit on an already logged card: update the stored meal to match.
    func updateLogged(entry: ChatEntry, response: FoodLogResponse) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[index].content = .food(response, logged: true)
        persist()
        guard let meal = store.meal(requestId: response.rid) else { return }
        let ids = meal.healthSampleIds
        store.replaceItems(of: meal, with: response)
        Task {
            await HealthWriter.shared.remove(sampleIds: ids)
            let fresh = await HealthWriter.shared.write(meal)
            meal.healthSampleIds = fresh
            store.touch()
        }
    }

    /// Applies the settings a coach reply proposed.
    func applySettings(entry: ChatEntry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }), case .answer(let answer) = entries[index].content,
              let proposal = answer.settings, !proposal.isEmpty else { return }
        var profile = store.profile
        if let offset = proposal.kcal_offset { profile.goalOffset = offset }
        if let protein = proposal.protein_g_per_kg { profile.proteinPerKg = protein }
        if let factor = proposal.activity_factor { profile.activityFactor = factor }
        if let need = proposal.sleep_need_hours { profile.sleepNeedHours = need }
        store.profile = profile
        var goal = Goal.load() ?? Goal(kind: .custom, text: "", startDate: .now, deadline: Calendar.current.date(byAdding: .weekOfYear, value: 12, to: .now)!, startWeightKg: profile.kg, targetWeightKg: nil)
        if let text = proposal.goal_text { goal.text = text }
        if let kind = proposal.goal_kind.flatMap(Goal.Kind.init(rawValue:)) { goal.kind = kind }
        if let deadline = proposal.deadline {
            let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM-dd"; formatter.timeZone = .current
            if let date = formatter.date(from: deadline) { goal.deadline = date }
        }
        if let target = proposal.target_weight_kg { goal.targetWeightKg = target }
        if !goal.text.isEmpty { goal.save() }
        var web: [String: Any] = [:]
        if let mode = proposal.rest_mode { web["restMode"] = mode }
        if let cap = proposal.rest_cap_s { web["restCap"] = cap }
        if let target = proposal.rest_target_bpm { web["restTarget"] = target }
        if !web.isEmpty { webProfileUpdater?(web) }
        entries[index].settingsApplied = true
        persist()
        health?.objectWillChange.send()
    }

    /// Sends the message before a failed reply again. Attachments are not kept, so they need re-adding.
    func retry(entry: ChatEntry) async {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }), index > 0, case .user(let text, _) = entries[index - 1].content else { return }
        entries.remove(at: index)
        entries.remove(at: index - 1)
        persist()
        await send(text, attachments: [])
    }

    func adoptPlan(entry: ChatEntry, plan: PlanResponse) {
        guard let plans, let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        plans.adopt(plan, prompt: "Imported in the coach chat")
        entries[index].content = .plan(plan, adopted: true)
        persist()
    }

    /// Takes a logged card back out of the day.
    func unlog(entry: ChatEntry, response: FoodLogResponse) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[index].content = .food(response, logged: false)
        persist()
        if let meal = store.meal(requestId: response.rid) {
            let ids = meal.healthSampleIds
            store.delete(meal)
            Task { await HealthWriter.shared.remove(sampleIds: ids) }
        }
    }

    private func replace(at index: Int, with content: ChatEntry.Content) {
        guard index < entries.count else { return }
        entries[index].content = content
        persist()
    }
}
