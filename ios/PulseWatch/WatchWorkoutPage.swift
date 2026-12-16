import SwiftUI
import WatchKit

/// The guide on the wrist: exercise, set, rest progress, reps entry, and the
/// cue that just arrived, with a haptic for each one.
struct WatchWorkoutPage: View {
    @ObservedObject var streamer: WorkoutStreamer
    @State private var reps = 10
    @State private var weight = 0.0

    private var guide: [String: Any] { streamer.companion["guide"] as? [String: Any] ?? [:] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if guide.isEmpty {
                    Text("Workout").font(.headline)
                    Text("Start a Sets-mode session on the iPhone and the plan's cues show here.").font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text(guide["exercise"] as? String ?? "Free sets").font(.headline).lineLimit(2)
                    if let done = guide["setsDone"] as? Int, let total = guide["setsPrescribed"] as? Int, total > 0 {
                        Text("Set \(min(done + 1, total)) of \(total)" + ((guide["next"] as? String).map { " · \($0)" } ?? "")).font(.caption2).foregroundStyle(.secondary)
                    }
                    phaseRow
                    if let warning = guide["warning"] as? String {
                        Label(warning, systemImage: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(.orange)
                    }
                    if let nudge = streamer.nudge { Text(nudge).font(.caption).fixedSize(horizontal: false, vertical: true) }
                    if guide["pendingSet"] as? Bool == true { entry }
                }
            }
            .padding(.horizontal, 6)
        }
        .navigationTitle("Workout")
        .onChange(of: streamer.nudgeKind) { _, tagged in
            let kind = tagged?.components(separatedBy: "#").first
            switch kind {
            case "ready": WKInterfaceDevice.current().play(.success)
            case "setEnded": WKInterfaceDevice.current().play(.notification)
            case "warning": WKInterfaceDevice.current().play(.failure)
            case "start": WKInterfaceDevice.current().play(.click)
            default: break
            }
        }
        .onChange(of: guide["pendingSet"] as? Bool) { _, pending in
            guard pending == true else { return }
            if let last = guide["lastReps"] as? Int { reps = last }
            if let kg = guide["lastKg"] as? Double { weight = kg }
        }
    }

    private var phaseRow: some View {
        let phase = guide["phase"] as? String ?? "idle"
        return HStack(spacing: 6) {
            switch phase {
            case "working":
                Label("Set running", systemImage: "flame.fill").foregroundStyle(.red)
            case "resting":
                let elapsed = guide["restElapsed"] as? Int ?? 0
                let planned = guide["restPlanned"] as? Int
                Gauge(value: Double(elapsed), in: 0...Double(max(planned ?? 150, elapsed, 1))) { Text("rest") } currentValueLabel: { Text("\(elapsed)").font(.caption2) }
                    .gaugeStyle(.accessoryCircularCapacity).tint(.orange).frame(width: 36, height: 36)
                VStack(alignment: .leading) {
                    Text("Resting \(elapsed) s").font(.caption2.weight(.semibold))
                    if let target = guide["restTarget"] as? Int { Text("ready at \(target) bpm").font(.caption2).foregroundStyle(.secondary) }
                }
            case "ready":
                Label("Ready. Go.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case "done":
                Label("Plan done", systemImage: "flag.checkered")
            default:
                Label("Waiting for the first set", systemImage: "hourglass").foregroundStyle(.secondary)
            }
        }
        .font(.caption.weight(.semibold))
    }

    private var entry: some View {
        VStack(spacing: 6) {
            HStack {
                Picker("Reps", selection: $reps) { ForEach(1...40, id: \.self) { Text("\($0)").tag($0) } }
                    .frame(width: 64, height: 50)
                Picker("kg", selection: $weight) { ForEach(Array(stride(from: 0.0, through: 150.0, by: 2.5)), id: \.self) { Text($0 == 0 ? "— kg" : String(format: "%g kg", $0)).tag($0) } }
                    .frame(height: 50)
            }
            Button("Log set") {
                streamer.logSet(reps: reps, weight: weight > 0 ? weight : nil)
                WKInterfaceDevice.current().play(.click)
            }
            .tint(.blue)
        }
    }
}
