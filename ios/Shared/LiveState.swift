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
    var refresh: Double        // seconds the app expects between widget reloads
    var history: LiveHistory?  // the session so far, while recording
    var updated: Date

    /// Readings older than this are shown as the last known value, not live.
    var isLive: Bool { connected && Date().timeIntervalSince(updated) < 120 }

    /// The same state as it would look `seconds` later if the heart kept the
    /// last rate: the sweep moves on so the trace keeps drawing between reloads.
    func advanced(by seconds: Int) -> LiveState {
        guard seconds > 0, let bpm, bpm > 0 else { return self }
        var next = self
        next.trace = Array((trace + Array(repeating: bpm, count: seconds)).suffix(60))
        next.beats = beats + Double(seconds) * Double(bpm) / 60
        next.tick = tick + seconds
        return next
    }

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
