import Foundation

/// Training load, the exponentially weighted acute and chronic averages,
/// monotony and strain, and rolling baselines. Pure functions over daily
/// values, oldest first.
enum TrainingMetrics {
    static let zoneWeights = [1.0, 2.0, 3.0, 4.0]

    /// Edwards points when the session recorded a load, otherwise zone minutes × weight / 10.
    static func load(of session: SessionSummary) -> Double {
        if let load = session.load { return load }
        guard let times = session.times, times.count == 4 else { return (session.tracked ?? 0) / 60 * 2 / 10 }
        return zip(times, zoneWeights).reduce(0) { $0 + $1.0 / 60 * $1.1 } / 10
    }

    /// Daily load for the window ending today: Pulse sessions plus Apple Health workouts without Pulse data.
    static func dailyLoads(sessions: [SessionSummary], workoutMinutes: [Double?], days: Int, now: Date = .now, calendar: Calendar = .current) -> [Double] {
        var loads = [Double](repeating: 0, count: days)
        for session in sessions {
            let age = calendar.dateComponents([.day], from: calendar.startOfDay(for: session.endedDate), to: calendar.startOfDay(for: now)).day ?? -1
            guard age >= 0, age < days else { continue }
            loads[days - 1 - age] += load(of: session)
        }
        for (index, minutes) in workoutMinutes.suffix(days).enumerated() where index < loads.count {
            if loads[index] == 0, let minutes { loads[index] += minutes * 2 / 10 }
        }
        return loads
    }

    /// Exponentially weighted moving average over the series, λ = 2 / (n + 1).
    static func ewma(_ values: [Double], days n: Int) -> Double {
        let lambda = 2 / Double(n + 1)
        var average = 0.0
        for (index, value) in values.enumerated() {
            average = index == 0 ? value : lambda * value + (1 - lambda) * average
        }
        return average
    }

    struct LoadSummary: Equatable {
        var today: Double
        var acute: Double
        var chronic: Double
        var acwr: Double?
        var monotony: Double?
        var strain: Double?
        var weekTotal: Double
        var daysWithData: Int
    }

    static func summarise(loads: [Double]) -> LoadSummary {
        let week = Array(loads.suffix(7))
        let weekMean = week.reduce(0, +) / Double(max(1, week.count))
        let variance = week.reduce(0) { $0 + pow($1 - weekMean, 2) } / Double(max(1, week.count))
        let sd = sqrt(variance)
        let monotony: Double? = sd > 0 ? weekMean / sd : nil
        let acute = ewma(loads, days: 7), chronic = ewma(loads, days: 28)
        let history = loads.count
        return LoadSummary(today: loads.last ?? 0, acute: acute, chronic: chronic,
                           acwr: chronic > 0 && history >= 14 ? acute / chronic : nil,
                           monotony: monotony, strain: monotony.map { week.reduce(0, +) * $0 },
                           weekTotal: week.reduce(0, +), daysWithData: loads.filter { $0 > 0 }.count)
    }

    struct Baseline: Equatable { var mean: Double; var sd: Double; var count: Int }

    /// Mean and standard deviation of the non-nil values; nil below `minimum` days.
    static func baseline(_ values: [Double?], minimum: Int = 7) -> Baseline? {
        let present = values.compactMap { $0 }
        guard present.count >= minimum else { return nil }
        let mean = present.reduce(0, +) / Double(present.count)
        let sd = sqrt(present.reduce(0) { $0 + pow($1 - mean, 2) } / Double(present.count))
        return Baseline(mean: mean, sd: sd, count: present.count)
    }

    static func recentMean(_ values: [Double?], days: Int) -> Double? {
        let present = values.suffix(days).compactMap { $0 }
        guard !present.isEmpty else { return nil }
        return present.reduce(0, +) / Double(present.count)
    }
}
