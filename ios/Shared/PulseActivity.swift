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
        var rest: RestInfo?
        var trace: [Int]           // BPM per second for the last minute, oldest first, 0 = no reading
        var beats: Double          // beats counted up to the newest trace entry
        var tick: Int              // trace entries so far; moves the sweep head
        var updated: Date

        /// Recording, Paused, or the connection state.
        var status: String {
            if recording { return paused ? "Paused" : "Recording" }
            return state
        }
    }

    struct RestInfo: Codable, Hashable {
        var state: String      // working, resting, ready
        var set: Int
        var peak: Int?
        var target: Int
        var elapsed: Int?
        var progress: Double?

        var text: String {
            switch state {
            case "working": return "Set \(set) · \(peak ?? 0) bpm"
            case "resting": return "Set \(set) done · rest \(PulseFormat.duration(Double(elapsed ?? 0))) → \(target)"
            case "ready": return "Ready for set \(set + 1)"
            default: return ""
            }
        }

        /// Fits beside the BPM: "Set 3", "Rest 0:42" or "Ready".
        var short: String {
            switch state {
            case "working": return "Set \(set)"
            case "resting": return "Rest " + PulseFormat.duration(Double(elapsed ?? 0))
            case "ready": return "Ready"
            default: return ""
            }
        }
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
