import Foundation

enum Intent: String, Codable { case food, planCreate, planAdjust, question, other }

enum FactoryError: LocalizedError {
    case invalid(String)
    case tooLong(Int)
    case provider(String)
    case cancelled
    case timeout

    var errorDescription: String? {
        switch self {
        case .invalid(let detail): return "The reply could not be read: " + detail
        case .tooLong(let bytes): return "The request is too long for the shortcut (\(bytes / 1024) KB)."
        case .provider(let message): return message
        case .cancelled: return "Cancelled."
        case .timeout: return "No reply from the shortcut within a minute."
        }
    }
}

/// Builds requests from contracts/prompts.md and turns replies into typed
/// results. Decoding failures are retried once with the error quoted back.
enum PromptFactory {
    static let preamble = """
    You are the nutrition and training assistant inside the Pulse app. The user's stated goal is in the context under "goal"; every reply serves that goal and its deadline. Reply with ONE JSON object only, matching the schema below. No prose, no markdown, no code fences. Use metric units. Numbers are estimates: when unsure, choose typical values and set "confidence" accordingly. Never give a diagnosis, medication advice or doses. If the user describes symptoms, a condition or medication, reply {"rid":"<rid>","kind":"medical-referral"}.
    """

    static let maxBytes = 8 * 1024
    static let attachmentLimit = 4 * 1024

    static func newRid() -> String { String(UUID().uuidString.prefix(8)).lowercased() }

    static func foodPrompt(rid: String, context: CompanionContext, text: String, attachmentText: String?) -> String {
        let system = """
        \(preamble)
        rid: \(rid)
        Task: turn what the user ate into food items with portions and nutrition. One item per food. Infer sensible portions from the words ("a bowl", "large"), local cuisine and the context. If text was extracted from a label, use its printed values per serving and multiply by the servings eaten. Put foods you cannot identify in "unresolved". If one short question would fix a big uncertainty (for example the size of a pizza), put it in "question", otherwise null. In "reply" write one friendly sentence (under 200 characters) that reacts to the meal using the context: how it sits against today's target and protein, or a tip. No greetings.
        Schema: \(Contracts.schemaText("food-log"))
        """
        return assemble(system: system, context: context.json(), user: text, attachmentText: attachmentText)
    }

    static func foodQuestionPrompt(rid: String, context: CompanionContext, text: String) -> String {
        let system = """
        \(preamble)
        rid: \(rid)
        Task: this is the food chat. Answer only questions about what the user eats: portions, calories, macros, swaps, what to eat next against "today" and the goal. "headline" answers in one sentence, "points" up to four short supporting lines with numbers. If the question is about training, sleep, readiness, the plan or anything else, reply with kind "off-topic". Medical questions get kind "medical-referral".
        Schema: \(Contracts.schemaText("answer"))
        """
        return assemble(system: system, context: context.json(), user: text, attachmentText: nil)
    }

    static func coachPrompt(rid: String, context: CompanionContext, text: String, attachmentText: String?) -> String {
        let system = """
        \(preamble)
        rid: \(rid)
        Task: you are this user's coach, in an ongoing conversation about their training, plan, readiness, vitals, food balance and the decisions you've made together. The context carries the goal and deadline, today's briefing, readiness and its inputs, sleep, load, weight trend, hydration, today's intake, the plan and today's routine, recent sessions and "recent_conversation": the last turns in full and earlier days compressed, with what was proposed and what was actually applied. Treat that conversation as shared memory: pick up where it left off, refer back to what you agreed or noticed before, notice progress since then, and never ask for something the context already has. Talk like a coach who is on their side: friendly, encouraging, honest, specific, using their numbers, celebrating what went well before correcting what didn't. Keep every reply anchored to the goal and its deadline: say how today's choice moves them towards it, and steer back gently when they drift. No lectures, no filler. When the user asks for or agrees to a concrete change to the plan, put it in "plan_edits" (ops: set-reps value number, set-load value string, set-rest value seconds, add-set, remove-set set_index, replace-exercise value new name, remove-exercise, add-exercise value {"name","sets":[{"reps","rest_s","load"}]}, move-day value weekday, note value string; "week" and "weekday" from the plan in the context; exercise names exactly as listed) and summarise them in "plan_note"; the app applies them only when the user taps Apply. Propose edits, don't assume them. Likewise, when the vitals or the user's feedback call for changing the goal, deadline, target weight, daily calorie offset, protein per kg, activity factor, sleep need, or the rest timer between sets (rest_mode adaptive or fixed, rest_cap_s the longest rest, rest_target_bpm for fixed mode), put the new values in "settings" with a one-line "reason"; the app applies them only when the user taps Apply. Current values are in the context. "headline" is your main reply in one or two sentences, "points" up to five short lines with the reasoning or next steps. If the user wants to log food, point them to the Food tab in one line (kind "answer"). Medical questions get kind "medical-referral"; unrelated topics get kind "off-topic".
        Schema: \(Contracts.schemaText("answer"))
        """
        return assemble(system: system, context: context.json(), user: text, attachmentText: attachmentText)
    }

    static func questionPrompt(rid: String, context: CompanionContext, text: String) -> String {
        let system = """
        \(preamble)
        rid: \(rid)
        Task: you are this user's coach for food, training, sleep and recovery, continuing a conversation. "recent_conversation" holds the last turns and earlier days, so build on what was said before and don't ask again for what it already has; "profile", "today", "readiness", "recent_sessions" and "plan" are live data. Answer the question or concern directly, in a warm, encouraging, plain voice that keeps the goal in view: "headline" is one sentence that answers it, "points" up to five short supporting points with the relevant numbers. Suggest concrete foods or sessions when asked. Cite the type of source you rely on in "sources" (a guideline, a position stand, a textbook), not URLs. If the question is medical, reply with kind "medical-referral". If it is unrelated to food, training, sleep or recovery, reply with kind "off-topic".
        Schema: \(Contracts.schemaText("answer"))
        """
        return assemble(system: system, context: context.json(), user: text, attachmentText: nil)
    }

    static func briefingPrompt(rid: String, context: CompanionContext) -> String {
        let system = """
        \(preamble)
        rid: \(rid)
        Task: write today's coach briefing from the context alone. "headline": one sentence, under 90 characters, that says what today is for, against the plan's session for today and the readiness band (for example "Yesterday's lift leaves today for a light walk" or "Green light for the lower day: go heavy"). "points": exactly three short lines, each under 110 characters: 1) what to do today, naming the planned session and any change to it; 2) food, against today's target, protein and remaining calories; 3) recovery, from sleep, HRV, hydration or the weight trend, whichever matters most. Use the numbers. No greetings, no disclaimers. "confidence" reflects how much data the context has. kind is "answer".
        Schema: \(Contracts.schemaText("answer"))
        """
        return assemble(system: system, context: context.json(), user: "Today's briefing.", attachmentText: nil)
    }

    /// A plan the user already has, pasted or attached, transcribed into the contract.
    static func planImportPrompt(rid: String, context: CompanionContext, text: String, attachmentText: String?) -> String {
        let system = """
        \(preamble)
        rid: \(rid)
        Task: the user is giving you their own training plan, in the message or the attached text. Transcribe it faithfully into the schema: keep the exercise names, sets, reps (or seconds/minutes), loads and rests as written; do not invent exercises or change the structure. Map day labels to weekdays 1 Monday to 7 Sunday (Day 1 → Monday, Day 2 → Tuesday, and so on, unless the document names weekdays). Group into weeks if the document does; otherwise one week. Take "name" from the document's title, "goal" from the document or the user's stated goal, and in "rationale" say in one sentence what you kept and anything you could not place.
        Shape, exactly: {"rid":"…","kind":"plan","name":"…","goal":"…","rationale":"…","weeks":[{"days":[{"weekday":1,"focus":"…","exercises":[{"name":"…","sets":[{"reps":10,"load":"…","rest_s":90}]}]}]}]}
        Schema: \(Contracts.schemaText("plan"))
        """
        return assemble(system: system, context: context.json(), user: text.isEmpty ? "Here is my plan." : text, attachmentText: attachmentText)
    }

    /// True when a coach message is handing over a plan rather than asking a question.
    static func looksLikePlanImport(_ text: String, hasDocument: Bool) -> Bool {
        let lower = text.lowercased()
        let cues = ["my plan", "this plan", "current plan", "my program", "my programme", "my routine", "workout plan", "training plan", "import", "use this", "here is my", "here's my", "follow this", "load this"]
        if hasDocument { return cues.contains(where: lower.contains) || lower.contains("plan") || lower.contains("workout") || lower.contains("program") || text.count < 60 }
        // Pasted plans: several lines with sets or reps.
        let lines = text.split(separator: "\n").count
        let setsLike = lower.contains("x") && (lower.contains("reps") || lower.contains("sets") || lower.range(of: #"\d+\s*[x×]\s*\d+"#, options: .regularExpression) != nil)
        return cues.contains(where: lower.contains) && (lines >= 3 || setsLike)
    }

    static func planPrompt(rid: String, context: CompanionContext, text: String) -> String {
        let system = """
        \(preamble)
        rid: \(rid)
        Task: write a training plan the user can follow in the Pulse app. Respect the days per week, equipment, time per session and goal. Prescribe sets: strength sets have "reps"; timed work has "seconds" or "minutes" instead (never leave all three empty); add a "load" note and "rest_s". Use target_zone (1 easy, 2 moderate, 3 hard) for cardio and target_rpe for strength. Weekdays are 1 Monday to 7 Sunday. Keep exercise names conventional so they can be reused across weeks. Write one week unless asked for more. Explain the structure in "rationale" in one or two sentences, using the readiness and recent sessions in the context.
        Shape, exactly: {"rid":"…","kind":"plan","name":"…","goal":"…","rationale":"…","weeks":[{"days":[{"weekday":1,"focus":"Upper push","exercises":[{"name":"Dumbbell bench press","sets":[{"reps":10,"load":"moderate","rest_s":90}],"target_rpe":8}]}]}]}
        Schema: \(Contracts.schemaText("plan"))
        """
        return assemble(system: system, context: context.json(), user: text, attachmentText: nil)
    }

    static func planAdjustPrompt(rid: String, context: CompanionContext, plan: PlanResponse, performance: [[String: Any]], note: String) -> String {
        let system = """
        \(preamble)
        rid: \(rid)
        Task: adjust the current plan based on last week's performance and the user's note. Return only edits; do not rewrite the plan. Prefer small changes: one variable per exercise. Ops: set-reps (value number), set-load (value string), set-rest (value seconds), add-set, remove-set (set_index), replace-exercise (value new name), remove-exercise, add-exercise (value {"name","sets":[{"reps","rest_s","load"}]}), move-day (value weekday), note (value string). Name exercises exactly as in the plan. Explain each edit in "reason" using the performance data (sets done versus prescribed, peak heart rate, rest to ready, volume).
        Schema: \(Contracts.schemaText("plan-adjust"))
        """
        var compact: [String: Any] = ["name": plan.name, "weeks": plan.weeks.enumerated().map { weekIndex, week in
            ["week": weekIndex + 1, "days": week.days.map { day in
                ["weekday": day.weekday, "focus": day.focus, "exercises": day.exercises.map { exercise in
                    ["name": exercise.name, "sets": exercise.sets.map { ["reps": $0.reps ?? 0, "seconds": $0.seconds ?? 0, "rest_s": $0.rest_s ?? 0, "load": $0.load ?? ""] }]
                }]
            }]
        }]
        compact["last_week_performance"] = performance
        let planJSON = (try? JSONSerialization.data(withJSONObject: compact, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return assemble(system: system, context: context.json(), user: (note.isEmpty ? "Review last week and adjust." : note) + "\n[PLAN]\n" + planJSON, attachmentText: nil)
    }

    static func assemble(system: String, context: String, user: String, attachmentText: String?) -> String {
        var attachment = ""
        if let attachmentText, !attachmentText.isEmpty {
            let trimmed = String(attachmentText.utf8.prefix(attachmentLimit)).map { String($0) } ?? attachmentText
            attachment = "\n[ATTACHED TEXT]\n" + trimmed + (attachmentText.utf8.count > attachmentLimit ? "\n[truncated]" : "")
        }
        return "SYSTEM\n\(system)\n\nCONTEXT\n\(context)\n\nUSER\n\(user)\(attachment)"
    }

    static func retryPrompt(_ original: String, error: String) -> String {
        original + "\n\nYour previous reply did not match the schema: \(error). Reply again with ONE JSON object only."
    }

    /// Keyword routing; a trained classifier can replace this later.
    static func classify(_ text: String) -> Intent {
        let lower = text.lowercased()
        let medical = ["diagnos", "symptom", "medication", "dose", "mg of", "prescri", "chest pain", "diabet", "blood pressure", "insulin", "pill"]
        if medical.contains(where: lower.contains) { return .other }
        let question = ["?", "should i", "how much", "how many", "is it ok", "can i", "what is", "why", "suggest", "idea", "recommend", "what should", "what can i", "options", "plan my", "help me"]
        let logging = ["i ate", "i had", "just had", "just ate", "for breakfast", "for lunch", "for dinner", "snack:", "drank", "log ", "logged"]
        if logging.contains(where: lower.contains) { return .food }
        if question.contains(where: lower.contains) { return .question }
        return .food
    }

    /// Finds the JSON object in a reply, tolerating code fences and prose around it.
    static func extractJSON(_ text: String) -> Data? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        return Data(text[start...end].utf8)
    }

    static func decode<T: Decodable>(_ text: String, as type: T.Type) throws -> T {
        guard let data = extractJSON(text) else { throw FactoryError.invalid("no JSON object in the reply") }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch let DecodingError.keyNotFound(key, _) {
            throw FactoryError.invalid("missing \"\(key.stringValue)\"")
        } catch let DecodingError.typeMismatch(_, context) {
            throw FactoryError.invalid("wrong type at " + context.codingPath.map(\.stringValue).joined(separator: "."))
        } catch let DecodingError.dataCorrupted(context) {
            throw FactoryError.invalid(context.debugDescription.contains("end") || context.debugDescription.contains("Unexpected") ? "the JSON was cut off or malformed" : context.debugDescription)
        } catch {
            throw FactoryError.invalid(error.localizedDescription)
        }
    }

    /// Sends, validates, retries once, and records the exchange.
    static func request<T: Decodable>(_ prompt: String, rid: String, intent: Intent, provider: AIProvider, images: [Data] = [],
                                      log: PromptLog, as type: T.Type) async throws -> (value: T, usage: AIReply) {
        guard prompt.utf8.count <= maxBytes || provider.acceptsLongPrompts else { throw FactoryError.tooLong(prompt.utf8.count) }
        let started = Date()
        let budget = intent == .planCreate || intent == .planAdjust ? 8000 : 1500
        var reply = try await provider.send(AIRequest(rid: rid, prompt: prompt, images: images, maxOutputTokens: budget))
        var spent = reply
        do {
            let result = try decode(reply.text, as: T.self)
            log.record(rid: rid, intent: intent, provider: provider.name, prompt: prompt, reply: spent, status: "ok", seconds: Date().timeIntervalSince(started))
            return (result, spent)
        } catch FactoryError.invalid(let detail) {
            reply = try await provider.send(AIRequest(rid: rid, prompt: retryPrompt(prompt, error: detail), images: images, maxOutputTokens: budget))
            spent.inputTokens += reply.inputTokens
            spent.outputTokens += reply.outputTokens
            spent.costUSD += reply.costUSD
            spent.text = reply.text
            do {
                let result = try decode(reply.text, as: T.self)
                log.record(rid: rid, intent: intent, provider: provider.name, prompt: prompt, reply: spent, status: "ok-retry", seconds: Date().timeIntervalSince(started))
                return (result, spent)
            } catch {
                log.record(rid: rid, intent: intent, provider: provider.name, prompt: prompt, reply: spent, status: "invalid", seconds: Date().timeIntervalSince(started))
                throw error
            }
        }
    }
}

/// Local, redacted record of requests for debugging; seven days.
final class PromptLog: ObservableObject {
    struct Entry: Codable, Identifiable {
        var id: String { rid + status }
        var rid: String
        var intent: String
        var provider: String
        var promptBytes: Int
        var reply: String
        var status: String
        var seconds: Double
        var at: Date
        var inputTokens: Int?
        var outputTokens: Int?
        var costUSD: Double?
    }

    /// Spend recorded since the given date (API provider only).
    func spent(since: Date) -> Double { entries.filter { $0.at >= since }.reduce(0) { $0 + ($1.costUSD ?? 0) } }
    var spentAllTime: Double { UserDefaults.standard.double(forKey: "companion.spentUSD") }

    private static let key = "companion.promptLog"
    @Published private(set) var entries: [Entry]

    init() {
        if let data = UserDefaults.standard.data(forKey: PromptLog.key), let saved = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = saved.filter { Date().timeIntervalSince($0.at) < 7 * 86_400 }
        } else {
            entries = []
        }
    }

    func record(rid: String, intent: Intent, provider: String, prompt: String, reply: AIReply, status: String, seconds: Double) {
        entries.insert(Entry(rid: rid, intent: intent.rawValue, provider: provider, promptBytes: prompt.utf8.count,
                             reply: String(reply.text.prefix(2000)), status: status, seconds: seconds, at: Date(),
                             inputTokens: reply.inputTokens, outputTokens: reply.outputTokens, costUSD: reply.costUSD), at: 0)
        if reply.costUSD > 0 { UserDefaults.standard.set(spentAllTime + reply.costUSD, forKey: "companion.spentUSD") }
        if entries.count > 100 { entries.removeLast(entries.count - 100) }
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: PromptLog.key) }
    }
}
