import Foundation

/// The latest live snapshot, written by the app to the App Group so the Home
/// Screen, Lock Screen and StandBy widgets can draw it.
struct LiveState: Codable {
    static let group = "group.com.vikyathshirva.pulse"
    static let key = "liveState"
    static let widgetKind = "PulseWidget"

    var bpm: Int?
    var connected: Bool
    var status: String
    var zoneName: String
    var zoneColor: String
    var zones: [ZoneSlice]
    var recording: Bool
    var paused: Bool
    var tracked: Double
    var kcal: Double?
    var rest: PulseActivityAttributes.RestInfo?
    var trace: [Int]
    var beats: Double
    var tick: Int
    var updated: Date

    /// Readings older than this are shown as the last known value, not live.
    var isLive: Bool { connected && Date().timeIntervalSince(updated) < 120 }

    static var defaults: UserDefaults? { UserDefaults(suiteName: group) }

    static func load() -> LiveState? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(LiveState.self, from: data)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        LiveState.defaults?.set(data, forKey: LiveState.key)
    }
}
