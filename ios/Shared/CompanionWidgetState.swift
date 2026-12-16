import Foundation

/// What the GTG and Food widgets show, written by the app to the App Group.
struct CompanionWidgetState: Codable {
    static let key = "companionWidgetState"

    var gtgScore: Int?
    var band: String?
    var reason: String?
    var confidence: String?
    var intakeKcal: Double
    var targetKcal: Double?
    var remainingKcal: Double?
    var proteinG: Double
    var proteinTargetG: Double?
    var burnedKcal: Double?
    var goalText: String?
    var goalDaysLeft: Int?
    var updated: Date

    static func load() -> CompanionWidgetState? {
        guard let data = UserDefaults(suiteName: LiveState.group)?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(CompanionWidgetState.self, from: data)
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults(suiteName: LiveState.group)?.set(data, forKey: CompanionWidgetState.key) }
    }

    static let sample = CompanionWidgetState(gtgScore: 72, band: "Maintain", reason: "Slept well; load steady", confidence: "High",
                                             intakeKcal: 1420, targetKcal: 2200, remainingKcal: 780, proteinG: 96, proteinTargetG: 128, burnedKcal: 1650, goalText: "Visible abs by March", goalDaysLeft: 61, updated: .now)
}
