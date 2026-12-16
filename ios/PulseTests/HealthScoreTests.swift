import XCTest
@testable import Pulse

final class HealthScoreTests: XCTestCase {
    func testEWMAAndSummary() {
        let loads = [Double](repeating: 10, count: 28)
        let summary = TrainingMetrics.summarise(loads: loads)
        XCTAssertEqual(summary.acute, 10, accuracy: 0.01)
        XCTAssertEqual(summary.chronic, 10, accuracy: 0.5)
        XCTAssertEqual(summary.acwr!, 1, accuracy: 0.06)
        XCTAssertNil(summary.monotony)   // no variation
        var spike = loads
        spike[27] = 60; spike[26] = 50; spike[25] = 40
        XCTAssertGreaterThan(TrainingMetrics.summarise(loads: spike).acwr!, 1.5)
        XCTAssertNil(TrainingMetrics.summarise(loads: Array(loads.prefix(10))).acwr)
    }

    func testSleepScore() {
        let good = Scores.sleep(asleepSeconds: 7.5 * 3600, inBedSeconds: 8 * 3600, bedtimeMinutes: 23 * 60, bedtimeBaseline: [23 * 60, 23 * 60 + 10, 22 * 60 + 50], needHours: 7.5)
        XCTAssertEqual(good.score, 0.6 * 100 + 0.3 * 100 * (7.5 / 8) + 10, accuracy: 0.01)
        let short = Scores.sleep(asleepSeconds: 5 * 3600, inBedSeconds: 7 * 3600, bedtimeMinutes: 2 * 60 + 24 * 60, bedtimeBaseline: [23 * 60, 23 * 60, 23 * 60], needHours: 7.5)
        XCTAssertFalse(short.consistent)
        XCTAssertEqual(short.score, 0.6 * (100 * 5 / 7.5) + 0.3 * 100 * (5.0 / 7), accuracy: 0.01)
    }

    func testGTGWeightsAndBands() {
        // Steady baseline, today in line: everything near 50 → Maintain with high confidence... load balanced gives 100.
        let hrv = [Double?](repeating: 50, count: 27) + [50]
        let resting = [Double?](repeating: 55, count: 28)
        let sleep = Scores.sleep(asleepSeconds: 7.5 * 3600, inBedSeconds: 8 * 3600, bedtimeMinutes: nil, bedtimeBaseline: [], needHours: 7.5)
        let load = TrainingMetrics.summarise(loads: [Double](repeating: 10, count: 28))
        var input = Scores.GTGInput(hrvSeries: hrv, restingHRSeries: resting, sleep: sleep, load: load)
        var result = Scores.gtg(input)
        // HRV and resting HR have zero SD, so they are excluded; sleep (98) and load (100) remain.
        XCTAssertNil(result.hrv)
        XCTAssertEqual(result.confidence, .medium)
        XCTAssertEqual(result.band, .push)
        XCTAssertEqual(result.score, ((0.3 * sleep.score + 0.25 * 100) / 0.55).rounded(), accuracy: 0.6)

        // A varied HRV baseline with a 7-day dip pulls the score down.
        var varied: [Double?] = (0..<28).map { 50 + 8 * sin(Double($0)) }
        for i in 21..<28 { varied[i] = 30 }
        input.hrvSeries = varied
        input.restingHRSeries = (0..<28).map { 55 + 3 * sin(Double($0)) }
        result = Scores.gtg(input)
        XCTAssertLessThan(result.hrv!, 20)
        XCTAssertEqual(result.confidence, .high)
        XCTAssertTrue(result.reason.lowercased().contains("hrv"))
        // Yesterday's hard session takes 10 off.
        let before = result.score
        input.yesterdayZone3Minutes = 30
        XCTAssertEqual(Scores.gtg(input).score, max(0, before - 10), accuracy: 1)
        // Nothing available at all.
        let empty = Scores.gtg(Scores.GTGInput())
        XCTAssertEqual(empty.confidence, .low)
        XCTAssertEqual(empty.score, 50)
    }

    func testHydrationAndWeightTrend() {
        var input = Scores.GTGInput()
        input.hydrationFraction = 0.5
        let dry = Scores.gtg(input)
        XCTAssertEqual(dry.hydration, 50)
        XCTAssertEqual(dry.score, 50)
        input.hydrationFraction = 1.2
        XCTAssertEqual(Scores.gtg(input).hydration, 100)
        input.weeklyWeightChange = -0.02
        input.goalKind = "cut"
        let crash = Scores.gtg(input)
        XCTAssertEqual(crash.weightTrend, 40)
        XCTAssertTrue(crash.reason.lowercased().contains("dropping"))
        input.weeklyWeightChange = -0.005
        XCTAssertEqual(Scores.gtg(input).weightTrend, 100)
        input.goalKind = "gain"
        XCTAssertEqual(Scores.gtg(input).weightTrend, 50)
    }

    func testGoalProgress() {
        let goal = Goal(kind: .cut, text: "lose 5 kg", startDate: Calendar.current.date(byAdding: .day, value: -30, to: .now)!,
                        deadline: Calendar.current.date(byAdding: .day, value: 60, to: .now)!, startWeightKg: 85, targetWeightKg: 80)
        XCTAssertEqual(goal.totalDays, 90)
        XCTAssertEqual(goal.daysLeft, 60)
        XCTAssertEqual(goal.weightProgress(current: 83)!, 0.4, accuracy: 0.001)
        XCTAssertNil(goal.weightProgress(current: nil))
        var log = BodyLog()
        for offset in 0..<14 {
            let date = Calendar.current.date(byAdding: .day, value: -offset, to: .now)!
            log.days[Meal.dayKey(date)] = BodyLog.Day(weightKg: offset < 7 ? 84 : 85)
        }
        XCTAssertEqual(log.weeklyChangeFraction()!, -1.0 / 85, accuracy: 0.0001)
    }

    func testLoadFromSessions() {
        let session = SessionSummary(ended: Date().timeIntervalSince1970 * 1000, started: nil, tracked: 1800, kcal: nil, load: nil, mode: "cardio", times: [600, 600, 600, 0], series: nil)
        XCTAssertEqual(TrainingMetrics.load(of: session), (10 * 1 + 10 * 2 + 10 * 3) / 10, accuracy: 0.001)
        let loads = TrainingMetrics.dailyLoads(sessions: [session], workoutMinutes: [], days: 28)
        XCTAssertEqual(loads.last!, 6, accuracy: 0.001)
        XCTAssertEqual(loads.dropLast().reduce(0, +), 0)
    }
}
