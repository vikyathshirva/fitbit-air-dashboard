import ActivityKit
import Foundation

/// Live Activity payload shared by the app and the widget extension.
struct PulseActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var bpm: Int?
        var state: String          // Live, Waiting for signal, Disconnected…
        var zoneName: String       // active zone label, empty below Zone 1
        var zoneColor: String      // hex of the active zone, or the base red
        var zones: [ZoneSlice]     // time in each zone; shown only while recording
        var recording: Bool
        var paused: Bool
        var tracked: Double        // seconds with valid readings this session
        var kcal: Double?
        var updated: Date
    }

    var source: String             // "fitbit" or "watch"
}

struct ZoneSlice: Codable, Hashable, Identifiable {
    var name: String
    var color: String
    var range: String
    var seconds: Double
    var id: String { name }
}

enum PulseFormat {
    static func duration(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded(.down))
        let hours = whole / 3600, minutes = whole / 60 % 60, remainder = whole % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, remainder)
            : String(format: "%02d:%02d", minutes, remainder)
    }
}
