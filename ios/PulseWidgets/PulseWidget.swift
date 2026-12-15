import SwiftUI
import WidgetKit

/// Home Screen, Lock Screen and StandBy widget: the latest BPM on the zone
/// color with a monitor trace of the last readings. The app refreshes it every
/// few seconds while open and about every 90 seconds while locked, so the
/// "updated" line shows how fresh the reading is.
struct PulseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: LiveState.widgetKind, provider: PulseProvider()) { entry in
            PulseWidgetView(entry: entry)
                .containerBackground(for: .widget) { PulseWidgetBackground(state: entry.state) }
        }
        .configurationDisplayName("Pulse")
        .description("Heart rate, zone and the trend of your session.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct PulseEntry: TimelineEntry {
    let date: Date
    let state: LiveState?
}

struct PulseProvider: TimelineProvider {
    func placeholder(in context: Context) -> PulseEntry {
        PulseEntry(date: .now, state: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (PulseEntry) -> Void) {
        completion(PulseEntry(date: .now, state: context.isPreview ? .sample : LiveState.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PulseEntry>) -> Void) {
        let state = LiveState.load()
        let now = Date()
        var entries = [PulseEntry(date: now, state: state)]
        // Re-render once a live reading would have gone stale, so the widget
        // stops looking live if the app was closed without disconnecting.
        let stale = state?.isLive == true ? now.addingTimeInterval(150) : now.addingTimeInterval(3600)
        entries.append(PulseEntry(date: stale, state: state))
        completion(Timeline(entries: entries, policy: .after(stale.addingTimeInterval(3600))))
    }
}

private struct PulseWidgetBackground: View {
    let state: LiveState?

    var body: some View {
        let color = Color(hex: state?.zoneColor ?? "#ff3b4d")
        LinearGradient(colors: [color.opacity(state?.isLive == true ? 0.6 : 0.3), Color.black.opacity(0.85)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .background(.black)
    }
}

private struct PulseWidgetView: View {
    let entry: PulseEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.isLuminanceReduced) private var dimmed

    private var state: LiveState? { entry.state }
    private var live: Bool { state?.isLive == true }
    private var bpmText: String { live ? (state?.bpm.map(String.init) ?? "--") : "--" }
    private var accent: Color { dimmed ? .white : Color(hex: state?.zoneColor ?? "#ff3b4d") }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(inlineText, systemImage: "heart.fill")
        case .accessoryCircular:
            circular
        case .accessoryRectangular:
            rectangular
        case .systemMedium:
            medium
        default:
            small
        }
    }

    private var inlineText: String {
        guard live, let state else { return "Pulse · " + (state?.connected == true ? (state?.status ?? "") : "not connected") }
        return "\(bpmText) bpm" + (state.zoneName.isEmpty ? "" : " · \(state.zoneName)")
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: "heart.fill").font(.caption2)
                Text(bpmText).font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
                Text("bpm").font(.system(size: 9))
            }
        }
        .widgetAccentable()
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(bpmText).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
                Text("bpm").font(.caption2)
                if live, let state, !state.zoneName.isEmpty { Text(state.zoneName).font(.caption2.weight(.semibold)) }
                Spacer()
                if live, let rest = state?.rest { Text(rest.short).font(.caption2.weight(.bold)) }
            }
            if live, let state {
                TrendChart(points: state.trend.points, span: state.trend.span, accent: .white, line: .white)
                    .frame(maxWidth: .infinity).frame(height: 22)
            } else {
                Text("Open Pulse to connect").font(.caption2)
            }
            freshness.font(.system(size: 9))
        }
        .widgetAccentable()
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            if live, let state {
                TrendChart(points: state.trend.points, span: state.trend.span, zones: state.zones, accent: accent, line: .white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Spacer(minLength: 0)
                Text("Open Pulse and connect to see your heart rate here.")
                    .font(.caption2).opacity(0.75).frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(bpmText).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                Text("bpm").font(.caption).opacity(0.8)
                Spacer()
                if live, let rest = state?.rest { RestPill(rest: rest) }
            }
            freshness.font(.system(size: 10)).opacity(0.75)
        }
        .padding(12)
        .foregroundStyle(.white)
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(bpmText).font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                        Text("bpm").font(.caption).opacity(0.8)
                    }
                    if live, let state, state.recording {
                        Text(PulseFormat.duration(state.tracked)).font(.caption.weight(.semibold).monospacedDigit())
                        if let kcal = state.kcal { Text("\(Int(kcal.rounded())) kcal").font(.caption2).opacity(0.8) }
                    }
                    freshness.font(.system(size: 10)).opacity(0.75)
                }
                .fixedSize()
                if live, let state {
                    TrendChart(points: state.trend.points, span: state.trend.span, zones: state.zones, accent: accent, line: .white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Text("Open Pulse and connect to see your heart rate here.")
                        .font(.caption).opacity(0.75).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if live, let state, state.recording { ZoneRow(zones: state.zones, paused: state.paused) }
        }
        .padding(12)
        .foregroundStyle(.white)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: "waveform.path.ecg").font(.caption2)
            Text("Pulse").font(.caption.weight(.semibold))
            Spacer()
            if live, let state {
                if let high = state.high, let low = state.low {
                    Text("\(low)–\(high)").font(.caption2.monospacedDigit()).opacity(0.7)
                }
                Text(state.zoneName.isEmpty ? state.status : state.zoneName.uppercased())
                    .font(.caption2.weight(.bold)).foregroundStyle(accent)
            }
        }
    }

    /// "Updated 12 s ago", ticking on its own without a reload.
    private var freshness: some View {
        Group {
            if let state, live {
                HStack(spacing: 3) {
                    Text(state.recording ? (state.paused ? "Paused" : "Recording") : "Live")
                    Text("·")
                    Text(state.updated, style: .relative) + Text(" ago")
                }
            } else if let state, state.bpm != nil {
                Text("Last reading ") + Text(state.updated, style: .relative) + Text(" ago")
            } else if let state, state.connected {
                Text(state.status)
            } else {
                Text("Not connected")
            }
        }
        .lineLimit(1)
    }
}

extension LiveState {
    /// Shown in the widget gallery.
    static let sample = LiveState(
        bpm: 128, connected: true, status: "Live", zoneName: "Zone 2", zoneColor: "#45e7a4",
        zones: [ZoneSlice(name: "Base", color: "#ff4054", range: "< 100", seconds: 120),
                ZoneSlice(name: "Zone 1", color: "#41c6ff", range: "100–119", seconds: 300),
                ZoneSlice(name: "Zone 2", color: "#45e7a4", range: "120–139", seconds: 420),
                ZoneSlice(name: "Zone 3", color: "#ffb73e", range: "140+", seconds: 0)],
        recording: true, paused: false, tracked: 840, kcal: 96, rest: nil,
        trace: Array(repeating: 128, count: 60), beats: 128, tick: 61, refresh: 3,
        history: LiveHistory(span: 840, points: samplePoints), updated: .now)

    private static var samplePoints: [HistoryPoint] {
        var points: [HistoryPoint] = []
        for at in stride(from: 0, through: 840, by: 10) {
            let t = Double(at)
            let wave: Double = 36 * sin(t / 180)
            let ripple: Double = 8 * sin(t / 37)
            points.append(HistoryPoint(at: t, bpm: Int(96 + wave + ripple)))
        }
        return points
    }
}
