import Foundation

/// Readiness and sleep scores per specs/001-health-companion/plan.md.
enum Scores {
    static func clamp(_ value: Double) -> Double { min(100, max(0, value)) }

    struct Sleep: Equatable {
        var score: Double
        var asleepHours: Double
        var inBedHours: Double
        var efficiency: Double
        var consistent: Bool
        var manual: Bool
    }

    /// 0.6 × duration against need + 0.3 × efficiency + 10 for a regular bedtime.
    static func sleep(asleepSeconds: Double, inBedSeconds: Double, bedtimeMinutes: Double?, bedtimeBaseline: [Double?], needHours: Double, manual: Bool = false) -> Sleep {
        let asleep = asleepSeconds / 3600, inBed = max(inBedSeconds, asleepSeconds) / 3600
        let duration = clamp(100 * asleep / max(needHours, 1))
        let efficiency = inBed > 0 ? asleep / inBed : 0
        var consistent = true
        if let bedtimeMinutes, let median = median(bedtimeBaseline.compactMap { $0 }) {
            consistent = abs(bedtimeMinutes - median) <= 90
        }
        let score = clamp(0.6 * duration + 0.3 * 100 * efficiency + (consistent ? 10 : 0))
        return Sleep(score: score, asleepHours: asleep, inBedHours: inBed, efficiency: efficiency, consistent: consistent, manual: manual)
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
    }

    enum Band: String { case push = "Push", maintain = "Maintain", easy = "Easy", rest = "Rest" }
    enum ConfidenceLevel: String { case high = "High", medium = "Medium", low = "Low" }

    struct GTGInput {
        var hrvSeries: [Double?] = []          // ms per day, oldest first (28)
        var restingHRSeries: [Double?] = []
        var sleep: Sleep?
        var load: TrainingMetrics.LoadSummary?
        var yesterdayZone3Minutes: Double = 0
        var yesterdayLoad: Double = 0
        var checkInEnergy: Int?
        var checkInSoreness: Int?
        var hydrationFraction: Double?       // yesterday's water / target
        var weeklyWeightChange: Double?      // fraction of body weight per week, + is gain
        var goalKind: String?
    }

    struct GTG: Equatable {
        var score: Double
        var band: Band
        var confidence: ConfidenceLevel
        var confidenceWeight: Double
        var hrv: Double?
        var restingHR: Double?
        var sleep: Double?
        var load: Double?
        var yesterdayPenalty: Double
        var checkIn: Double
        var reason: String
        var hydration: Double?
        var weightTrend: Double?
    }

    static func gtg(_ input: GTGInput) -> GTG {
        var components: [(name: String, score: Double, weight: Double, reasonLow: String, reasonHigh: String)] = []

        // Baselines need real day-to-day variation before a deviation means anything.
        if let baseline = TrainingMetrics.baseline(input.hrvSeries.map { $0.map(log) }), baseline.sd > 0.02,
           let recent = TrainingMetrics.recentMean(input.hrvSeries.map { $0.map(log) }, days: 7) {
            let z = (recent - baseline.mean) / baseline.sd
            components.append(("HRV", clamp(50 + 25 * z), 0.30, "HRV below your baseline", "HRV above your baseline"))
        }
        if let baseline = TrainingMetrics.baseline(input.restingHRSeries), baseline.sd > 0.5, let today = input.restingHRSeries.last ?? nil {
            let z = (today - baseline.mean) / baseline.sd
            components.append(("Resting HR", clamp(50 - 25 * z), 0.15, "resting heart rate up", "resting heart rate low"))
        }
        if let sleep = input.sleep {
            components.append(("Sleep", sleep.score, 0.30, sleep.asleepHours < 6 ? "short sleep" : "poor sleep", "slept well"))
        }
        if let load = input.load, load.daysWithData > 0 {
            var score = 70.0
            var reasonLow = "load easing"
            if let acwr = load.acwr {
                if acwr >= 0.8 && acwr <= 1.3 { score = 100 }
                else if acwr > 1.3 && acwr <= 1.5 { score = 100 - (acwr - 1.3) / 0.2 * 40; reasonLow = "load climbing fast" }
                else if acwr > 1.5 { score = 40; reasonLow = "load spiked this week" }
                else { score = 70 }
            } else if load.daysWithData >= 3 {
                score = 85
            }
            if let monotony = load.monotony, monotony > 2 { score -= 10; reasonLow = "no easy days this week" }
            components.append(("Load", clamp(score), 0.25, reasonLow, "load balanced"))
        }

        if let hydration = input.hydrationFraction {
            components.append(("Hydration", clamp(100 * hydration), 0.10, "under-hydrated yesterday", "well hydrated"))
        }
        if let change = input.weeklyWeightChange {
            // On a cut, losing faster than 1% a week reads as under-fuelling; on a gain, losing reads as under-eating.
            let cutting = ["cut", "abs", "recomp"].contains(input.goalKind ?? "")
            let gaining = input.goalKind == "gain"
            var score = 85.0
            var low = "weight trend off plan"
            if cutting {
                if change < -0.015 { score = 40; low = "weight dropping fast: eat more" } else if change < -0.0025 { score = 100 } else if change > 0.005 { score = 60; low = "weight creeping up on the cut" }
            } else if gaining {
                if change > 0.01 { score = 60; low = "weight rising fast: mostly fat" } else if change > 0.001 { score = 100 } else if change < -0.0025 { score = 50; low = "losing weight on a gain: eat more" }
            } else if abs(change) > 0.01 {
                score = 60
            }
            components.append(("Weight", clamp(score), 0.05, low, "weight trend on plan"))
        }
        let weightSum = components.reduce(0) { $0 + $1.weight }
        var score = weightSum > 0 ? components.reduce(0) { $0 + $1.score * $1.weight } / weightSum : 50
        let penalty: Double = (input.yesterdayZone3Minutes > 20 || (input.load.map { input.yesterdayLoad > 1.5 * max(0.1, $0.chronic) } ?? false)) ? -10 : 0
        var checkIn = 0.0
        if let energy = input.checkInEnergy, let soreness = input.checkInSoreness { checkIn = min(10, max(-10, Double(energy - soreness) * 2.5)) }
        score = clamp(score + penalty + checkIn)
        let band: Band = score >= 75 ? .push : score >= 55 ? .maintain : score >= 40 ? .easy : .rest
        let confidence: ConfidenceLevel = weightSum >= 0.85 ? .high : weightSum >= 0.55 ? .medium : .low
        var reason = components.isEmpty ? "No inputs yet: connect Apple Health or record sessions" : "all inputs near your baseline"
        // The limiting factor first; otherwise whatever stands out most.
        if let lowest = components.min(by: { $0.score < $1.score }), lowest.score <= 40 {
            reason = lowest.reasonLow
        } else if let extreme = components.max(by: { abs($0.score - 50) < abs($1.score - 50) }), abs(extreme.score - 50) >= 12 {
            reason = extreme.score < 50 ? extreme.reasonLow : extreme.reasonHigh
        }
        if penalty < 0 { reason += " · hard session yesterday" }
        func pick(_ name: String) -> Double? { components.first { $0.name == name }?.score }
        return GTG(score: score.rounded(), band: band, confidence: confidence, confidenceWeight: weightSum,
                   hrv: pick("HRV"), restingHR: pick("Resting HR"), sleep: pick("Sleep"), load: pick("Load"),
                   yesterdayPenalty: penalty, checkIn: checkIn, reason: reason.prefix(1).uppercased() + reason.dropFirst(),
                   hydration: pick("Hydration"), weightTrend: pick("Weight"))
    }
}
