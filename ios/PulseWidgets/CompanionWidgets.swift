import SwiftUI
import WidgetKit

struct CompanionEntry: TimelineEntry {
    let date: Date
    let state: CompanionWidgetState?
}

struct CompanionProvider: TimelineProvider {
    func placeholder(in context: Context) -> CompanionEntry { CompanionEntry(date: .now, state: .sample) }
    func getSnapshot(in context: Context, completion: @escaping (CompanionEntry) -> Void) {
        completion(CompanionEntry(date: .now, state: context.isPreview ? .sample : CompanionWidgetState.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<CompanionEntry>) -> Void) {
        let entry = CompanionEntry(date: .now, state: CompanionWidgetState.load())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(1800))))
    }
}

/// Readiness: the GTG score, band and reason.
struct GTGWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PulseGTGWidget", provider: CompanionProvider()) { entry in
            GTGWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color.black }
        }
        .configurationDisplayName("Good to go")
        .description("Today's readiness score and what's driving it.")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

struct GTGWidgetView: View {
    let entry: CompanionEntry
    @Environment(\.widgetFamily) private var family

    private var state: CompanionWidgetState? { entry.state }
    private var color: Color {
        switch state?.band {
        case "Push": return .green
        case "Maintain": return Color(hex: "#41c6ff")
        case "Easy": return .orange
        case "Rest": return .red
        default: return .secondary
        }
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(state?.gtgScore.map { "GTG \($0) · \(state?.band ?? "")" } ?? "GTG · open Pulse", systemImage: "figure.run")
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Gauge(value: Double(state?.gtgScore ?? 0), in: 0...100) { Text("GTG") } currentValueLabel: { Text("\(state?.gtgScore ?? 0)").font(.headline) }
                    .gaugeStyle(.accessoryCircular)
            }
            .widgetAccentable()
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(state?.gtgScore ?? 0)").font(.system(size: 24, weight: .bold, design: .rounded))
                    Text(state?.band ?? "No data").font(.caption.weight(.semibold))
                }
                Text(state?.reason ?? "Open Pulse to compute").font(.caption2).lineLimit(2)
            }
            .widgetAccentable()
        default:
            VStack(alignment: .leading, spacing: 6) {
                HStack { Text("Good to go").font(.caption.weight(.semibold)).foregroundStyle(.secondary); Spacer(); Image(systemName: "figure.run").font(.caption).foregroundStyle(color) }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(state?.gtgScore ?? 0)").font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(state?.band ?? "—").font(.headline).foregroundStyle(color)
                }
                Text(state?.reason ?? "Open the Health tab to compute").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                Spacer(minLength: 0)
                Text((state?.confidence ?? "") + (state.map { " · " + $0.updated.formatted(date: .omitted, time: .shortened) } ?? "")).font(.caption2).foregroundStyle(.tertiary)
            }
            .foregroundStyle(.white)
        }
    }
}

/// Food: eaten, remaining and protein for today.
struct FoodWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PulseFoodWidget", provider: CompanionProvider()) { entry in
            FoodWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color.black }
        }
        .configurationDisplayName("Food today")
        .description("Calories eaten and left, and protein.")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
    }
}

struct FoodWidgetView: View {
    let entry: CompanionEntry
    @Environment(\.widgetFamily) private var family
    private var state: CompanionWidgetState? { entry.state }

    var body: some View {
        let intake = Int((state?.intakeKcal ?? 0).rounded())
        let remaining = state?.remainingKcal.map { Int($0.rounded()) }
        switch family {
        case .accessoryInline:
            Label(remaining.map { $0 >= 0 ? "\(intake) eaten · \($0) left" : "\(intake) eaten · \(-$0) over" } ?? "\(intake) kcal eaten", systemImage: "fork.knife")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(intake)").font(.system(size: 24, weight: .bold, design: .rounded))
                    Text("kcal").font(.caption)
                }
                Text(remaining.map { $0 >= 0 ? "\($0) left" : "\(-$0) over" } ?? "No target").font(.caption2)
                Text("Protein \(Int((state?.proteinG ?? 0).rounded())) g" + (state?.proteinTargetG.map { " of \(Int($0.rounded()))" } ?? "")).font(.caption2)
            }
            .widgetAccentable()
        default:
            VStack(alignment: .leading, spacing: 6) {
                HStack { Text("Food today").font(.caption.weight(.semibold)).foregroundStyle(.secondary); Spacer(); Image(systemName: "fork.knife").font(.caption).foregroundStyle(Color(hex: "#45e7a4")) }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(intake)").font(.system(size: 36, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("kcal").font(.caption).foregroundStyle(.secondary)
                }
                if let target = state?.targetKcal, target > 0 {
                    ProgressView(value: min(1, Double(intake) / target)).tint(Double(intake) > target ? .orange : .green)
                    Text(remaining.map { $0 >= 0 ? "\($0) left of \(Int(target.rounded()))" : "\(-$0) over target" } ?? "").font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text("Set a target in Pulse").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text("Protein \(Int((state?.proteinG ?? 0).rounded())) g" + (state?.proteinTargetG.map { " / \(Int($0.rounded()))" } ?? "")).font(.caption2).foregroundStyle(.secondary)
            }
            .foregroundStyle(.white)
        }
    }
}
