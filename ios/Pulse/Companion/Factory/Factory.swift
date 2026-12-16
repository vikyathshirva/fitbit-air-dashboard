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

/// Everything the templates know about the user, as compact JSON.
struct PromptContext {
    var profile: ProfileExtra
    var eatenKcal: Double
    var targetKcal: Double
    var localTime: String
    var cuisineHint: String

    func json() -> String {
        var object: [String: Any] = [
            "today": ["eaten_kcal": Int(eatenKcal.rounded()), "target_kcal": Int(targetKcal.rounded())],
            "local_time": localTime,
            "cuisine_hint": cuisineHint,
        ]
        var person: [String: Any] = [:]
        if let kg = profile.kg { person["kg"] = kg }
        if profile.goalOffset != 0 { person["goal"] = "\(Int(profile.goalOffset)) kcal/day" }
        object["profile"] = person
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

/// Builds requests from contracts/prompts.md and turns replies into typed
/// results. Decoding failures are retried once with the error quoted back.
enum PromptFactory {
    static let preamble = """
    You are the nutrition and training assistant inside the Pulse app. Reply with ONE JSON object only, matching the schema below. No prose, no markdown, no code fences. Use metric units. Numbers are estimates: when unsure, choose typical values and set "confidence" accordingly. Never give a diagnosis, medication advice or doses. If the user describes symptoms, a condition or medication, reply {"rid":"<rid>","kind":"medical-referral"}.
    """

    static let maxBytes = 8 * 1024
    static let attachmentLimit = 4 * 1024

    static func newRid() -> String { String(UUID().uuidString.prefix(8)).lowercased() }

    static func foodPrompt(rid: String, context: PromptContext, text: String, attachmentText: String?) -> String {
        let system = """
        \(preamble)
        rid: \(rid)
        Task: turn what the user ate into food items with portions and nutrition. One item per food. Infer sensible portions from the words ("a bowl", "large"), local cuisine and the context. If text was extracted from a label, use its printed values per serving and multiply by the servings eaten. Put foods you cannot identify in "unresolved". If one short question would fix a big uncertainty (for example the size of a pizza), put it in "question", otherwise null. In "reply" write one friendly sentence (under 200 characters) that reacts to the meal using the context: how it sits against today's target and protein, or a tip. No greetings.
        Schema: \(Contracts.schemaText("food-log"))
        """
        return assemble(system: system, context: context.json(), user: text, attachmentText: attachmentText)
    }

    static func questionPrompt(rid: String, context: PromptContext, text: String) -> String {
        let system = """
        \(preamble)
        rid: \(rid)
        Task: answer a short nutrition or training question for this user in at most six points. Use the context numbers when relevant. Cite the type of source you rely on in "sources" (a guideline, a position stand, a textbook), not URLs. If the question is medical, reply with kind "medical-referral". If it is not about nutrition, training, sleep or recovery, reply with kind "off-topic".
        Schema: \(Contracts.schemaText("answer"))
        """
        return assemble(system: system, context: context.json(), user: text, attachmentText: nil)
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
        } catch {
            throw FactoryError.invalid(error.localizedDescription)
        }
    }

    /// Sends, validates, retries once, and records the exchange.
    static func request<T: Decodable>(_ prompt: String, rid: String, intent: Intent, provider: AIProvider, images: [Data] = [],
                                      log: PromptLog, as type: T.Type) async throws -> (value: T, usage: AIReply) {
        guard prompt.utf8.count <= maxBytes || provider.acceptsLongPrompts else { throw FactoryError.tooLong(prompt.utf8.count) }
        let started = Date()
        var reply = try await provider.send(AIRequest(rid: rid, prompt: prompt, images: images))
        var spent = reply
        do {
            let result = try decode(reply.text, as: T.self)
            log.record(rid: rid, intent: intent, provider: provider.name, prompt: prompt, reply: spent, status: "ok", seconds: Date().timeIntervalSince(started))
            return (result, spent)
        } catch FactoryError.invalid(let detail) {
            reply = try await provider.send(AIRequest(rid: rid, prompt: retryPrompt(prompt, error: detail), images: images))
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
