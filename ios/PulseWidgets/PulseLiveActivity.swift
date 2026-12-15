import ActivityKit
import SwiftUI
import WidgetKit

/// Lock Screen, StandBy and Dynamic Island presentation of a live session.
struct PulseLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PulseActivityAttributes.self) { context in
            LockScreenView(state: context.state)
                .activityBackgroundTint(Color(hex: context.state.zoneColor).opacity(0.22))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: "heart.fill").foregroundStyle(Color(hex: context.state.zoneColor))
                        Text(context.state.bpm.map(String.init) ?? "--")
                            .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text("bpm").font(.caption).foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing) {
                        if let rest = context.state.rest { RestPill(rest: rest) }
                        Text(context.state.zoneName.isEmpty ? context.state.state : context.state.zoneName)
                            .font(.caption.weight(.semibold))
                        if context.state.recording {
                            Text(PulseFormat.duration(context.state.tracked)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if context.state.recording { ZoneRow(zones: context.state.zones, paused: context.state.paused) }
                }
            } compactLeading: {
                Image(systemName: "heart.fill").foregroundStyle(Color(hex: context.state.zoneColor))
            } compactTrailing: {
                Text(context.state.bpm.map(String.init) ?? "--").monospacedDigit().fontWeight(.semibold)
            } minimal: {
                Image(systemName: "heart.fill").foregroundStyle(Color(hex: context.state.zoneColor))
            }
        }
    }
}

private struct LockScreenView: View {
    let state: PulseActivityAttributes.ContentState
    @Environment(\.showsWidgetContainerBackground) private var showsBackground

    var body: some View {
        if showsBackground {
            lockScreen
        } else {
            // StandBy: the system drops the background and scales the view up.
            StandByView(state: state)
        }
    }

    private var lockScreen: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: state.zoneColor).opacity(0.55), Color(hex: state.zoneColor).opacity(0.12)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "waveform.path.ecg").foregroundStyle(.white.opacity(0.9))
                    Text("Pulse").font(.headline)
                    Spacer()
                    Text(status).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(state.bpm.map(String.init) ?? "--")
                        .font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText())
                    Text("bpm").font(.subheadline).foregroundStyle(.white.opacity(0.8))
                    if !state.zoneName.isEmpty {
                        Text("· " + state.zoneName.uppercased()).font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.9))
                    }
                    if let rest = state.rest { RestPill(rest: rest) }
                    Spacer()
                    if state.recording {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(PulseFormat.duration(state.tracked)).font(.title3.weight(.semibold).monospacedDigit())
                            if let kcal = state.kcal { Text("\(Int(kcal.rounded())) kcal").font(.caption).foregroundStyle(.white.opacity(0.8)) }
                        }
                    }
                }
                if state.recording {
                    ZoneRow(zones: state.zones, paused: state.paused)
                } else if state.trace.contains(where: { $0 > 0 }) {
                    // Before a session starts, the last minute of heart rate.
                    let trend = TrendChart.points(fromTrace: state.trace)
                    TrendChart(points: trend.points, span: trend.span, zones: state.zones, accent: .white, line: .white)
                        .frame(maxWidth: .infinity).frame(height: 34)
                }
            }
            .padding(14)
        }
        .foregroundStyle(.white)
    }

    private var status: String { state.status }
}

/// Nightstand layout: a monitor strip across the width with the BPM beneath.
/// In Night Mode the system dims and tints everything red, so the trace is
/// drawn white and takes the tint; otherwise the glow follows the zone color.
private struct StandByView: View {
    let state: PulseActivityAttributes.ContentState
    @Environment(\.isLuminanceReduced) private var dimmed

    private var accent: Color { dimmed ? .white : Color(hex: state.zoneColor) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "waveform.path.ecg")
                Text("Pulse").font(.caption.weight(.semibold))
                Spacer()
                Text(state.status).font(.caption.weight(.semibold)).opacity(0.75)
            }
            MonitorTrace(trace: state.trace, beats: state.beats, tick: state.tick, window: 5, line: .white, glow: accent)
                .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(state.bpm.map(String.init) ?? "--")
                    .font(.system(size: 52, weight: .bold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText())
                Text("bpm").font(.subheadline).opacity(0.8)
                if !state.zoneName.isEmpty {
                    Text(state.zoneName.uppercased()).font(.caption.weight(.bold)).foregroundStyle(accent)
                }
                if let rest = state.rest { RestPill(rest: rest) }
                Spacer()
                if state.recording {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(PulseFormat.duration(state.tracked)).font(.title2.weight(.semibold).monospacedDigit())
                        if let kcal = state.kcal { Text("\(Int(kcal.rounded())) kcal").font(.caption).opacity(0.8) }
                    }
                }
            }
        }
        .padding(12)
        .foregroundStyle(.white)
    }
}

/// Small ring plus a word beside the BPM: amber filling as heart rate comes
/// down to the rest target, green when ready, red during a set.
struct RestPill: View {
    let rest: PulseActivityAttributes.RestInfo

    private var color: Color {
        switch rest.state {
        case "ready": return .green
        case "working": return .red
        default: return .orange
        }
    }

    private var progress: Double {
        rest.state == "resting" ? min(1, max(0, rest.progress ?? 0)) : 1
    }

    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                Circle().stroke(color.opacity(rest.state == "ready" ? 1 : 0.25), lineWidth: 3)
                Circle().trim(from: 0, to: progress).stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 14, height: 14)
            Text(rest.short)
                .font(.caption.weight(.bold)).monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1).fixedSize()
        }
    }
}

/// Time in each zone, each chip on its own color. Only shown once a session has begun.
struct ZoneRow: View {
    let zones: [ZoneSlice]
    let paused: Bool

    var body: some View {
        HStack(spacing: 6) {
            ForEach(zones) { zone in
                VStack(spacing: 2) {
                    Text(zone.name).font(.system(size: 10, weight: .semibold))
                    Text(PulseFormat.duration(zone.seconds)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(Color(hex: zone.color).opacity(zone.seconds > 0 ? 0.42 : 0.16), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .opacity(paused ? 0.6 : 1)
    }
}

extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex.replacingOccurrences(of: "#", with: "")).scanHexInt64(&value)
        self.init(red: Double((value >> 16) & 0xff) / 255, green: Double((value >> 8) & 0xff) / 255,
                  blue: Double(value & 0xff) / 255)
    }
}
