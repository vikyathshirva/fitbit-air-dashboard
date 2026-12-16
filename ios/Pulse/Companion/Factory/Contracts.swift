import Foundation

// Swift types for specs/001-health-companion/contracts/*.json. Keep field
// names identical to the JSON so the schema text and the decoder agree.

enum Confidence: String, Codable { case high, medium, low }

struct FoodLogResponse: Codable, Equatable {
    struct Item: Codable, Equatable, Identifiable {
        var name: String
        var portion: String
        var portion_g: Double?
        var kcal: Double
        var protein_g: Double
        var carbs_g: Double
        var fat_g: Double
        var fibre_g: Double?
        var sugar_g: Double?
        var sodium_mg: Double?
        var confidence: Confidence
        var note: String?
        var id: String { name + portion }

        /// Out of the bounds in plan.md: shown with a "check" mark, never dropped.
        var needsCheck: Bool {
            if kcal < 0 || kcal > 3000 { return true }
            if let grams = portion_g, grams > 0, protein_g + carbs_g + fat_g > 1.2 * grams { return true }
            if let sodium = sodium_mg, sodium > 10_000 { return true }
            return false
        }
    }

    var rid: String
    var kind: String
    var mealKind: String?
    var items: [Item]
    var unresolved: [String]?
    var question: String?
    var reply: String?
}

struct AnswerResponse: Codable, Equatable {
    var rid: String
    var kind: String        // answer | medical-referral | off-topic
    var headline: String?
    var points: [String]?
    var confidence: Confidence?
    var sources: [String]?
    var plan_edits: [PlanAdjustResponse.Edit]?
    var plan_note: String?
    var settings: SettingsProposal?
}

/// Changes to the goal and targets a coach reply proposes; applied only on tap.
struct SettingsProposal: Codable, Equatable {
    var goal_text: String?
    var goal_kind: String?
    var deadline: String?
    var target_weight_kg: Double?
    var kcal_offset: Double?
    var protein_g_per_kg: Double?
    var activity_factor: Double?
    var sleep_need_hours: Double?
    var rest_mode: String?
    var rest_cap_s: Int?
    var rest_target_bpm: Int?
    var reason: String?

    var isEmpty: Bool { goal_text == nil && goal_kind == nil && deadline == nil && target_weight_kg == nil && kcal_offset == nil && protein_g_per_kg == nil && activity_factor == nil && sleep_need_hours == nil && rest_mode == nil && rest_cap_s == nil && rest_target_bpm == nil }

    var lines: [String] {
        var out: [String] = []
        if let goal_text { out.append("Goal: " + goal_text) }
        if let goal_kind { out.append("Goal kind: " + goal_kind) }
        if let deadline { out.append("Deadline: " + deadline) }
        if let target_weight_kg { out.append(String(format: "Target weight: %.1f kg", target_weight_kg)) }
        if let kcal_offset { out.append("Calories: \(Int(kcal_offset)) kcal/day") }
        if let protein_g_per_kg { out.append(String(format: "Protein: %.1f g/kg", protein_g_per_kg)) }
        if let activity_factor { out.append(String(format: "Activity factor: %.1f", activity_factor)) }
        if let sleep_need_hours { out.append(String(format: "Sleep need: %.1f h", sleep_need_hours)) }
        if let rest_mode { out.append("Rest timer: " + rest_mode) }
        if let rest_cap_s { out.append("Longest rest: \(rest_cap_s) s") }
        if let rest_target_bpm { out.append("Rest target: \(rest_target_bpm) bpm") }
        return out
    }
}

struct PlanResponse: Codable, Equatable {
    struct SetSpec: Codable, Equatable {
        var reps: Int?
        var seconds: Int?
        var minutes: Double?
        var load: String?
        var rest_s: Int?

        /// "10", "45s" or "20 min".
        var label: String {
            if let reps { return "\(reps)" }
            if let seconds { return "\(seconds)s" }
            if let minutes { return minutes == minutes.rounded() ? "\(Int(minutes)) min" : String(format: "%.1f min", minutes) }
            return "—"
        }
    }
    struct Exercise: Codable, Equatable { var name: String; var sets: [SetSpec]; var target_zone: Int?; var target_rpe: Double?; var notes: String? }
    struct Day: Codable, Equatable {
        var weekday: Int
        var focus: String
        var exercises: [Exercise]

        init(weekday: Int, focus: String, exercises: [Exercise]) {
            self.weekday = weekday
            self.focus = focus
            self.exercises = exercises
        }

        private enum Keys: String, CodingKey { case weekday, day, focus, title, name, exercises, movements, workouts }
        private static let names = ["mon": 1, "tue": 2, "wed": 3, "thu": 4, "fri": 5, "sat": 6, "sun": 7]

        /// Accepts weekday as a number or a name, and a few alternative keys.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            if let number = try? container.decode(Int.self, forKey: .weekday) ?? container.decode(Int.self, forKey: .day) {
                weekday = number
            } else if let name = (try? container.decode(String.self, forKey: .weekday)) ?? (try? container.decode(String.self, forKey: .day)),
                      let number = Int(name) ?? Day.names[String(name.lowercased().prefix(3))] {
                weekday = number
            } else {
                throw DecodingError.keyNotFound(Keys.weekday, .init(codingPath: decoder.codingPath, debugDescription: "weekday"))
            }
            focus = (try? container.decode(String.self, forKey: .focus)) ?? (try? container.decode(String.self, forKey: .title)) ?? (try? container.decode(String.self, forKey: .name)) ?? "Session"
            exercises = (try? container.decode([Exercise].self, forKey: .exercises)) ?? (try? container.decode([Exercise].self, forKey: .movements)) ?? (try? container.decode([Exercise].self, forKey: .workouts)) ?? []
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: Keys.self)
            try container.encode(weekday, forKey: .weekday)
            try container.encode(focus, forKey: .focus)
            try container.encode(exercises, forKey: .exercises)
        }
    }

    struct Week: Codable, Equatable {
        var days: [Day]

        init(days: [Day]) { self.days = days }

        private enum Keys: String, CodingKey { case days, sessions, workouts, week }

        /// Accepts {days}, {sessions}, {workouts}, or a bare array of days.
        init(from decoder: Decoder) throws {
            if var unkeyed = try? decoder.unkeyedContainer() {
                var list: [Day] = []
                while !unkeyed.isAtEnd { list.append(try unkeyed.decode(Day.self)) }
                days = list
                return
            }
            let container = try decoder.container(keyedBy: Keys.self)
            days = (try? container.decode([Day].self, forKey: .days)) ?? (try? container.decode([Day].self, forKey: .sessions)) ?? (try? container.decode([Day].self, forKey: .workouts)) ?? []
            if days.isEmpty { throw DecodingError.keyNotFound(Keys.days, .init(codingPath: decoder.codingPath, debugDescription: "days")) }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: Keys.self)
            try container.encode(days, forKey: .days)
        }
    }

    var rid: String
    var kind: String
    var name: String
    var goal: String
    var rationale: String?
    var weeks: [Week]

    private enum Keys: String, CodingKey { case rid, kind, name, goal, rationale, weeks, days, plan }

    init(rid: String, kind: String, name: String, goal: String, rationale: String?, weeks: [Week]) {
        self.rid = rid; self.kind = kind; self.name = name; self.goal = goal; self.rationale = rationale; self.weeks = weeks
    }

    /// Accepts a top-level "days" (one week) as well as "weeks".
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        rid = (try? container.decode(String.self, forKey: .rid)) ?? ""
        kind = (try? container.decode(String.self, forKey: .kind)) ?? "plan"
        name = (try? container.decode(String.self, forKey: .name)) ?? "Plan"
        goal = (try? container.decode(String.self, forKey: .goal)) ?? ""
        rationale = try? container.decode(String.self, forKey: .rationale)
        if let weeks = try? container.decode([Week].self, forKey: .weeks), !weeks.isEmpty {
            self.weeks = weeks
        } else if let days = try? container.decode([Day].self, forKey: .days), !days.isEmpty {
            weeks = [Week(days: days)]
        } else {
            throw DecodingError.keyNotFound(Keys.weeks, .init(codingPath: decoder.codingPath, debugDescription: "weeks[].days"))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        try container.encode(rid, forKey: .rid)
        try container.encode(kind, forKey: .kind)
        try container.encode(name, forKey: .name)
        try container.encode(goal, forKey: .goal)
        try container.encodeIfPresent(rationale, forKey: .rationale)
        try container.encode(weeks, forKey: .weeks)
    }
}

struct PlanAdjustResponse: Codable, Equatable {
    struct Edit: Codable, Equatable {
        var op: String
        var week: Int
        var weekday: Int
        var exercise: String?
        var set_index: Int?
        var value: JSONValue?
        var reason: String?
    }
    var rid: String
    var kind: String
    var summary: String
    var edits: [Edit]
}

/// Any JSON value, for the free-form `value` of a plan edit.
enum JSONValue: Codable, Equatable {
    case string(String), number(Double), bool(Bool), null, array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

/// The schema files, bundled from specs/001-health-companion/contracts.
enum Contracts {
    static func schemaText(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name + ".schema", withExtension: "json", subdirectory: "contracts")
                ?? Bundle.main.url(forResource: name + ".schema", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "{}" }
        object["examples"] = nil
        object["$schema"] = nil
        guard let minified = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: minified, as: UTF8.self)
    }

    static func example<T: Decodable>(_ name: String, as type: T.Type, index: Int = 0) -> T? {
        guard let url = Bundle.main.url(forResource: name + ".schema", withExtension: "json", subdirectory: "contracts")
                ?? Bundle.main.url(forResource: name + ".schema", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let examples = object["examples"] as? [Any], index < examples.count,
              let encoded = try? JSONSerialization.data(withJSONObject: examples[index]) else { return nil }
        return try? JSONDecoder().decode(T.self, from: encoded)
    }
}
