import Foundation
import SwiftData

/// Meals and the day's balance. One SwiftData store in the App Group so the
/// widgets can read it; nothing here is touched by the main app.
@MainActor
final class FoodStore: ObservableObject {
    struct DayBalance {
        var intake: Double
        var protein: Double
        var carbs: Double
        var fat: Double
        var restingSoFar: Double?
        var sessionKcal: Double
        var burned: Double?
        var target: Double?
        var remaining: Double?
        var balance: Double?
        var proteinTarget: Double?
    }

    let container: ModelContainer
    let context: ModelContext
    @Published var profile: ProfileExtra { didSet { profile.save(); objectWillChange.send() } }
    @Published private(set) var version = 0

    init(inMemory: Bool = false) {
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        } else {
            let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: LiveState.group)
                ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            configuration = ModelConfiguration(url: folder.appendingPathComponent("Companion.store"))
        }
        container = try! ModelContainer(for: Meal.self, FoodItemRecord.self, PlanRecord.self, SetLog.self, configurations: configuration)
        context = container.mainContext
        profile = ProfileExtra.load()
    }

    func meals(on day: Date = .now) -> [Meal] {
        let key = Meal.dayKey(day)
        let descriptor = FetchDescriptor<Meal>(sortBy: [SortDescriptor(\.loggedAt, order: .reverse)])
        return ((try? context.fetch(descriptor)) ?? []).filter { $0.day == key }
    }

    func recentMeals(limit: Int = 60) -> [Meal] {
        var descriptor = FetchDescriptor<Meal>(sortBy: [SortDescriptor(\.loggedAt, order: .reverse)])
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    @discardableResult
    func log(_ response: FoodLogResponse, sourceText: String, attachmentNote: String?, provider: String, at date: Date = .now) -> Meal {
        let meal = Meal(loggedAt: date, kind: response.mealKind ?? FoodStore.guessKind(date), sourceText: sourceText,
                        attachmentNote: attachmentNote, provider: provider, requestId: response.rid)
        context.insert(meal)
        meal.items = response.items.enumerated().map { FoodItemRecord($0.element, order: $0.offset) }
        try? context.save()
        version += 1
        return meal
    }

    func meal(requestId: String) -> Meal? {
        let descriptor = FetchDescriptor<Meal>(predicate: #Predicate { $0.requestId == requestId })
        return (try? context.fetch(descriptor))?.first
    }

    /// Rewrites a logged meal's items after an edit in the chat.
    func replaceItems(of meal: Meal, with response: FoodLogResponse) {
        for item in meal.items { context.delete(item) }
        meal.items = response.items.enumerated().map { FoodItemRecord($0.element, order: $0.offset) }
        if let kind = response.mealKind { meal.kind = kind }
        try? context.save()
        version += 1
    }

    func delete(_ meal: Meal) {
        context.delete(meal)
        try? context.save()
        version += 1
    }

    func touch() {
        try? context.save()
        version += 1
    }

    static func guessKind(_ date: Date) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 4..<11: return "breakfast"
        case 11..<15: return "lunch"
        case 17..<22: return "dinner"
        default: return "snack"
        }
    }

    struct DayTotal { var intake = 0.0; var protein = 0.0; var carbs = 0.0; var fat = 0.0; var meals = 0 }

    /// Totals per day key across a range, from one fetch.
    func dailyTotals(from start: Date, to end: Date) -> [String: DayTotal] {
        let descriptor = FetchDescriptor<Meal>(predicate: #Predicate { $0.loggedAt >= start && $0.loggedAt <= end })
        var totals: [String: DayTotal] = [:]
        for meal in (try? context.fetch(descriptor)) ?? [] {
            var total = totals[meal.day] ?? DayTotal()
            total.intake += meal.kcal; total.protein += meal.protein; total.carbs += meal.carbs; total.fat += meal.fat; total.meals += 1
            totals[meal.day] = total
        }
        return totals
    }

    /// Intake, burn and remaining for a day, per plan.md.
    func balance(on day: Date = .now) -> DayBalance {
        let list = meals(on: day)
        let intake = list.reduce(0) { $0 + $1.kcal }
        let sessions = SessionSummary.load().filter { Calendar.current.isDate($0.endedDate, inSameDayAs: day) }
        let sessionKcal = sessions.reduce(0) { $0 + ($1.kcal ?? 0) }
        let sessionHours = sessions.reduce(0) { $0 + ($1.tracked ?? 0) } / 3600
        var resting: Double?
        var burned: Double?
        if let bmr = profile.bmr {
            let start = Calendar.current.startOfDay(for: day)
            let hours = Calendar.current.isDateInToday(day) ? min(24, Date().timeIntervalSince(start) / 3600) : 24
            resting = bmr * hours / 24
            // Session energy from Pulse is gross; take out the resting share it already contains.
            burned = resting! + max(0, sessionKcal - bmr * sessionHours / 24)
        }
        let target = profile.kcalTarget
        return DayBalance(intake: intake,
                          protein: list.reduce(0) { $0 + $1.protein },
                          carbs: list.reduce(0) { $0 + $1.carbs },
                          fat: list.reduce(0) { $0 + $1.fat },
                          restingSoFar: resting, sessionKcal: sessionKcal, burned: burned, target: target,
                          remaining: target.map { $0 - intake },
                          balance: burned.map { intake - $0 },
                          proteinTarget: profile.proteinTarget)
    }

    /// Seven days of sample meals for the simulator.
    func seedDemo() {
        guard recentMeals(limit: 1).isEmpty, let example = Contracts.example("food-log", as: FoodLogResponse.self) else { return }
        for daysAgo in 0..<7 {
            for (hour, kind) in [(8, "breakfast"), (13, "lunch"), (19, "dinner")] {
                guard daysAgo > 0 || hour <= Calendar.current.component(.hour, from: Date()) else { continue }
                let date = Calendar.current.date(bySettingHour: hour, minute: 10, second: 0, of: Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now)!)!
                var response = example
                response.mealKind = kind
                response.rid = "demo"
                log(response, sourceText: "Demo meal", attachmentNote: nil, provider: "demo", at: date)
            }
        }
    }
}
