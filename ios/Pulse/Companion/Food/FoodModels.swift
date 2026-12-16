import Foundation
import SwiftData

/// Companion profile: separate from the web app's profile so the main app
/// never depends on it. Stored under `companion.profile`.
struct ProfileExtra: Codable, Equatable {
    var kg: Double?
    var age: Int?
    var sex: String = "unspecified"   // female | male | unspecified
    var heightCm: Double?
    var sleepNeedHours: Double = 7.5
    var activityFactor: Double = 1.4
    var goalOffset: Double = -500
    var proteinPerKg: Double = 1.6
    var cuisineHint: String = "South Asian, Australian"

    static let key = "companion.profile"

    static func load() -> ProfileExtra {
        guard let data = UserDefaults.standard.data(forKey: key), let saved = try? JSONDecoder().decode(ProfileExtra.self, from: data) else { return ProfileExtra() }
        return saved
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: ProfileExtra.key) }
    }

    /// Mifflin–St Jeor resting energy per day; nil until weight, height and age are known.
    var bmr: Double? {
        guard let kg, let heightCm, let age else { return nil }
        let base = 10 * kg + 6.25 * heightCm - 5 * Double(age)
        switch sex {
        case "male": return base + 5
        case "female": return base - 161
        default: return base - 78
        }
    }

    var kcalTarget: Double? { bmr.map { $0 * activityFactor + goalOffset } }
    var proteinTarget: Double? { kg.map { $0 * proteinPerKg } }
}

@Model
final class Meal {
    @Attribute(.unique) var id: UUID
    var loggedAt: Date
    var kind: String
    var sourceText: String
    var attachmentNote: String?
    var provider: String
    var requestId: String
    @Relationship(deleteRule: .cascade, inverse: \FoodItemRecord.meal) var items: [FoodItemRecord]
    var healthSampleIds: [String]
    var notes: String?

    init(loggedAt: Date = .now, kind: String, sourceText: String, attachmentNote: String? = nil, provider: String, requestId: String) {
        id = UUID()
        self.loggedAt = loggedAt
        self.kind = kind
        self.sourceText = sourceText
        self.attachmentNote = attachmentNote
        self.provider = provider
        self.requestId = requestId
        items = []
        healthSampleIds = []
    }

    var kcal: Double { items.reduce(0) { $0 + $1.kcal } }
    var protein: Double { items.reduce(0) { $0 + $1.protein } }
    var carbs: Double { items.reduce(0) { $0 + $1.carbs } }
    var fat: Double { items.reduce(0) { $0 + $1.fat } }
    var day: String { Meal.dayKey(loggedAt) }

    static func dayKey(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

@Model
final class FoodItemRecord {
    var name: String
    var portionText: String
    var portionGrams: Double?
    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    var fibre: Double?
    var sugar: Double?
    var sodium: Double?
    var confidence: String
    var check: Bool
    var edited: Bool
    var order: Int
    var meal: Meal?

    init(_ item: FoodLogResponse.Item, order: Int) {
        name = item.name
        portionText = item.portion
        portionGrams = item.portion_g
        kcal = item.kcal
        protein = item.protein_g
        carbs = item.carbs_g
        fat = item.fat_g
        fibre = item.fibre_g
        sugar = item.sugar_g
        sodium = item.sodium_mg
        confidence = item.confidence.rawValue
        check = item.needsCheck
        edited = false
        self.order = order
    }
}

/// A Pulse session as cached from the web app's history (see InsightsBridge).
struct SessionSummary: Decodable {
    var ended: Double
    var started: Double?
    var tracked: Double?
    var kcal: Double?
    var load: Double?
    var mode: String?
    var times: [Double]?
    var series: [HistoryPoint]?

    static let key = "companion.history"

    static func load() -> [SessionSummary] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([SessionSummary].self, from: data)) ?? []
    }

    var endedDate: Date { Date(timeIntervalSince1970: ended / 1000) }
}
