import Foundation

/// The one thing the user is working towards. Set once at first launch,
/// then only changed by hand; every template and screen reads it.
struct Goal: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case cut, gain, abs, recomp, endurance, maintain, custom

        var title: String {
            switch self {
            case .cut: return "Cut: lose fat"
            case .gain: return "Build muscle, the cut is done"
            case .abs: return "Visible abs"
            case .recomp: return "Recomp: lose fat, keep strength"
            case .endurance: return "Get fitter for long walks and runs"
            case .maintain: return "Maintain and feel better"
            case .custom: return "Something else"
            }
        }

        /// Daily calorie offset the kind implies; the user can still change it.
        var offset: Double {
            switch self {
            case .cut: return -500
            case .gain: return 250
            case .abs: return -400
            case .recomp: return -150
            case .endurance: return 0
            case .maintain: return 0
            case .custom: return 0
            }
        }

        var proteinPerKg: Double { self == .maintain || self == .endurance ? 1.4 : 1.8 }
    }

    static let key = "companion.goal"
    static let examples: [(Kind, String)] = [
        (.abs, "Visible abs by the end of 3 months"),
        (.gain, "Build muscle, I'm done with the cut"),
        (.cut, "I need to cut: lose 5 kg"),
        (.recomp, "Lose a little fat without losing strength"),
        (.endurance, "Get fitter for long walks and a 10 km"),
        (.maintain, "Hold my weight and sleep better"),
    ]

    var kind: Kind
    var text: String
    var startDate: Date
    var deadline: Date
    var startWeightKg: Double?
    var targetWeightKg: Double?

    var totalDays: Int { max(1, Calendar.current.dateComponents([.day], from: startDate, to: deadline).day ?? 1) }
    var daysLeft: Int { max(0, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now), to: deadline).day ?? 0) }
    var timeFraction: Double { min(1, max(0, 1 - Double(daysLeft) / Double(totalDays))) }

    /// Share of the weight change achieved, when start and target are known.
    func weightProgress(current: Double?) -> Double? {
        guard let start = startWeightKg, let target = targetWeightKg, let current, abs(start - target) > 0.1 else { return nil }
        return min(1.5, max(0, (start - current) / (start - target)))
    }

    static func load() -> Goal? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Goal.self, from: data)
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Goal.key) }
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}

/// Weight and water by day, kept locally and mirrored to Apple Health.
struct BodyLog: Codable {
    struct Day: Codable { var weightKg: Double?; var waterMl: Double = 0 }
    static let key = "companion.bodyLog"
    var days: [String: Day] = [:]

    static func load() -> BodyLog {
        guard let data = UserDefaults.standard.data(forKey: key), let saved = try? JSONDecoder().decode(BodyLog.self, from: data) else { return BodyLog() }
        return saved
    }

    func save() { if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: BodyLog.key) } }

    func weight(on date: Date) -> Double? { days[Meal.dayKey(date)]?.weightKg }
    func water(on date: Date) -> Double { days[Meal.dayKey(date)]?.waterMl ?? 0 }

    /// Latest weight on or before the date.
    func latestWeight(before date: Date = .now) -> (Double, Date)? {
        for offset in 0..<60 {
            let day = Calendar.current.date(byAdding: .day, value: -offset, to: date)!
            if let weight = weight(on: day) { return (weight, day) }
        }
        return nil
    }

    /// Mean weight over a window ending at the date, nil without samples.
    func meanWeight(days count: Int, endingAt date: Date = .now) -> Double? {
        let values = (0..<count).compactMap { weight(on: Calendar.current.date(byAdding: .day, value: -$0, to: date)!) }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    /// Change per week as a fraction of body weight, from the last two weeks; needs two readings a week apart.
    func weeklyChangeFraction(endingAt date: Date = .now) -> Double? {
        guard let recent = meanWeight(days: 7, endingAt: date),
              let earlier = meanWeight(days: 7, endingAt: Calendar.current.date(byAdding: .day, value: -7, to: date)!), earlier > 0 else { return nil }
        return (recent - earlier) / earlier
    }
}
