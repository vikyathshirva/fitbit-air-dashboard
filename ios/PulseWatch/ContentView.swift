import SwiftUI

/// Three pages: live heart rate, today's picture from the phone, and vitals
/// from the watch's own Health store.
struct ContentView: View {
    @ObservedObject var streamer: WorkoutStreamer
    @StateObject private var vitals = WatchVitals()

    var body: some View {
        TabView {
            livePage
            todayPage
            vitalsPage
        }
        .tabViewStyle(.verticalPage)
        .onAppear { vitals.refresh() }
    }

    private var companion: [String: Any] { streamer.companion }

    private var livePage: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "waveform.path.ecg").foregroundStyle(.red)
                if let zone = companion["zoneName"] as? String, !zone.isEmpty, streamer.isRunning {
                    Text(zone.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(zoneColor)
                }
            }
            Text(streamer.bpm.map { "\($0)" } ?? "--")
                .font(.system(size: 46, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
            if streamer.isRunning, let recording = companion["recording"] as? Bool, recording, let tracked = companion["tracked"] as? Double {
                Text(duration(tracked) + ((companion["kcal"] as? Double).map { " · \(Int($0)) kcal" } ?? "")).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Text(streamer.statusText).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Button(streamer.isRunning ? "Stop" : "Start") {
                if streamer.isRunning { streamer.stop() } else { streamer.start() }
            }
            .tint(streamer.isRunning ? .gray : .red)
            .disabled(streamer.isBusy)
        }
        .padding(.horizontal)
        .animation(.default, value: streamer.bpm)
    }

    private var zoneColor: Color {
        guard let hex = companion["zoneColor"] as? String else { return .red }
        var value: UInt64 = 0
        Scanner(string: hex.replacingOccurrences(of: "#", with: "")).scanHexInt64(&value)
        return Color(red: Double((value >> 16) & 0xff) / 255, green: Double((value >> 8) & 0xff) / 255, blue: Double(value & 0xff) / 255)
    }

    private var todayPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let score = companion["gtg"] as? Int {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(score)").font(.system(size: 34, weight: .bold, design: .rounded))
                        Text(companion["band"] as? String ?? "").font(.headline).foregroundStyle(bandColor)
                        Spacer()
                        Text("GTG").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    }
                    if let reason = companion["reason"] as? String { Text(reason).font(.caption2).foregroundStyle(.secondary) }
                } else {
                    Text("Open Pulse on the iPhone for today's score.").font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                if let intake = companion["intake"] as? Double {
                    HStack {
                        Label("\(Int(intake)) kcal", systemImage: "fork.knife").font(.footnote)
                        Spacer()
                        if let remaining = companion["remaining"] as? Double {
                            Text(remaining >= 0 ? "\(Int(remaining)) left" : "\(Int(-remaining)) over").font(.footnote.weight(.semibold)).foregroundStyle(remaining >= 0 ? .green : .orange)
                        }
                    }
                    if let protein = companion["protein"] as? Double {
                        Text("Protein \(Int(protein)) g" + ((companion["proteinTarget"] as? Double).map { " of \(Int($0))" } ?? "")).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if let goal = companion["goal"] as? String {
                    Divider()
                    Label(goal, systemImage: "target").font(.caption2)
                    if let days = companion["goalDays"] as? Int { Text("\(days) days left").font(.caption2).foregroundStyle(.secondary) }
                }
                if let routine = companion["routine"] as? String {
                    Divider()
                    Label(routine, systemImage: "dumbbell").font(.caption2)
                }
            }
            .padding(.horizontal, 6)
        }
        .navigationTitle("Today")
    }

    private var bandColor: Color {
        switch companion["band"] as? String {
        case "Push": return .green
        case "Maintain": return .blue
        case "Easy": return .orange
        case "Rest": return .red
        default: return .secondary
        }
    }

    private var vitalsPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                vital("HRV", vitals.hrv.map { String(format: "%.0f ms", $0) }, "waveform.path.ecg")
                vital("Resting HR", vitals.restingHR.map { String(format: "%.0f bpm", $0) }, "heart.fill")
                vital("Steps", vitals.steps.map { String(format: "%.0f", $0) }, "figure.walk")
                vital("Sleep", vitals.sleepHours.map { String(format: "%.1f h", $0) }, "moon.zzz.fill")
                if let updated = vitals.updated { Text("Updated " + updated.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(.tertiary) }
                Button("Refresh") { vitals.refresh() }.font(.caption)
            }
            .padding(.horizontal, 6)
        }
        .navigationTitle("Vitals")
    }

    private func vital(_ title: String, _ value: String?, _ symbol: String) -> some View {
        HStack {
            Label(title, systemImage: symbol).font(.footnote)
            Spacer()
            Text(value ?? "—").font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(value == nil ? .secondary : .primary)
        }
    }

    private func duration(_ seconds: Double) -> String {
        let whole = Int(seconds)
        return whole >= 3600 ? String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60) : String(format: "%02d:%02d", whole / 60, whole % 60)
    }
}
