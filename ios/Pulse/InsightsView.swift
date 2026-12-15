import Charts
import SwiftUI

/// Native replacement for the web app's Insights dialog.
struct InsightsView: View {
    @ObservedObject var bridge: InsightsBridge
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            List {
                if let model = bridge.model {
                    metrics(model)
                    sessionSection(model)
                    recoverySection(model.recovery)
                    profileSection(model)
                }
                historySection
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Insights")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { bridge.isPresented = false }
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    // MARK: Sections

    private func metrics(_ model: InsightsModel) -> some View {
        Section {
            HStack(alignment: .top, spacing: 0) {
                Metric(title: "Average", value: Format.number(model.average), unit: "bpm")
                Divider()
                Metric(title: "Live effort", value: Format.number(model.effort), unit: "%")
                Divider()
                Metric(title: "Training load", value: Format.number(model.load, decimals: 1), unit: "pts")
            }
            .padding(.vertical, 4)
            if !model.note.isEmpty {
                Text(model.note).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text(model.state + " · " + model.tracked + " tracked")
                .textCase(nil)
        }
    }

    private func sessionSection(_ model: InsightsModel) -> some View {
        Section("Session") {
            if model.session.visible {
                Button {
                    bridge.send("session")
                } label: {
                    Label(model.session.label, systemImage: model.session.recording ? "stop.circle.fill" : "record.circle")
                        .foregroundStyle(model.session.recording ? Color.primary : Color.red)
                }
                if model.session.recording {
                    Button {
                        bridge.send("pause")
                    } label: {
                        Label(model.session.pauseLabel ?? "Pause",
                              systemImage: model.session.paused == true ? "play.circle" : "pause.circle")
                    }
                    LabeledContent("Estimated burn", value: model.kcal.map { "\(Int($0)) kcal" } ?? "Set up calories")
                }
            } else {
                Text(model.previewing ? "Preview data. Connect a sensor to record a session." : "Connect a sensor, then start a session to record zones, calories and load.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func recoverySection(_ recovery: RecoveryModel) -> some View {
        Section {
            if recovery.hasData {
                RecoveryChart(points: recovery.points ?? [])
                    .frame(height: 110)
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 4, trailing: 16))
                HStack(alignment: .top, spacing: 0) {
                    Metric(title: "At finish", value: Format.number(recovery.finish), unit: "bpm", compact: true)
                    Divider()
                    Metric(title: "1 minute", value: recovery.afterOne, unit: "", compact: true)
                    Divider()
                    Metric(title: "2 minutes", value: recovery.afterTwo, unit: "", compact: true)
                }
            }
            Text(recovery.help).font(.footnote).foregroundStyle(.secondary)
            if recovery.actionVisible {
                Button(recovery.actionLabel) { bridge.send("recovery") }
                    .disabled(!recovery.actionEnabled)
            }
        } header: {
            HStack {
                Text("Heart rate recovery")
                Spacer()
                Text(recovery.status).foregroundStyle(.secondary)
            }
            .textCase(nil)
        }
    }

    private func profileSection(_ model: InsightsModel) -> some View {
        Section {
            Button {
                bridge.pendingProfile = true
                bridge.isPresented = false
            } label: {
                LabeledContent("Heart rate profile", value: model.profileSummary)
            }
            .foregroundStyle(.primary)
        }
    }

    private var historySection: some View {
        Section {
            if bridge.history.isEmpty {
                Text("Completed sessions appear here.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(bridge.history) { record in
                NavigationLink {
                    SessionDetailView(record: record)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(record.endedDate, format: .dateTime.day().month(.abbreviated).hour().minute())
                        Text(summary(record)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            if !bridge.history.isEmpty {
                Button("Clear history", role: .destructive) { confirmClear = true }
            }
        } header: {
            Text("History").textCase(nil)
        } footer: {
            Text("The pulse animation is generated from BPM and is not an ECG. Calories, load, effort and recovery are fitness estimates, not medical measurements.")
        }
        .confirmationDialog("Delete all saved sessions?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear history", role: .destructive) { bridge.send("clearHistory") }
        }
    }

    private func summary(_ record: SessionRecord) -> String {
        var parts = [Format.duration(record.tracked)]
        if let average = record.average { parts.append("\(Int(average)) bpm avg") }
        if let kcal = record.kcal { parts.append("\(Int(kcal.rounded())) kcal") }
        if let source = record.sourceName { parts.append(source) }
        return parts.joined(separator: " · ")
    }
}

private struct Metric: View {
    let title: String
    let value: String
    let unit: String
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: compact ? 17 : 24, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                if !unit.isEmpty { Text(unit).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
    }
}

/// Mirrors drawRecovery in charts.js: the curve breaks at signal gaps.
struct RecoveryChart: View {
    let points: [RecoveryPoint]
    private let maxGap = 6.0

    private var segmented: [(segment: Int, point: RecoveryPoint)] {
        var segment = 0
        var previous: RecoveryPoint?
        return points.map { point in
            if let previous, point.breakBefore == true || point.elapsed - previous.elapsed > maxGap { segment += 1 }
            previous = point
            return (segment, point)
        }
    }

    var body: some View {
        Chart {
            ForEach(Array(segmented.enumerated()), id: \.offset) { _, item in
                AreaMark(x: .value("Seconds", item.point.elapsed), y: .value("BPM", item.point.bpm),
                         series: .value("Segment", item.segment))
                    .foregroundStyle(.linearGradient(colors: [.red.opacity(0.28), .red.opacity(0)],
                                                     startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Seconds", item.point.elapsed), y: .value("BPM", item.point.bpm),
                         series: .value("Segment", item.segment))
                    .foregroundStyle(.red)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if let first = points.first {
                PointMark(x: .value("Seconds", first.elapsed), y: .value("BPM", first.bpm)).foregroundStyle(.red)
            }
            if points.count > 1, let last = points.last {
                PointMark(x: .value("Seconds", last.elapsed), y: .value("BPM", last.bpm)).foregroundStyle(.red)
            }
        }
        .chartXScale(domain: 0...120)
        .chartYScale(domain: yDomain)
        .chartXAxis {
            AxisMarks(values: [0, 60, 120]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                AxisValueLabel {
                    if let seconds = value.as(Double.self) {
                        Text(seconds == 0 ? "Finish" : "\(Int(seconds / 60)) min")
                    }
                }
            }
        }
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
    }

    private var yDomain: ClosedRange<Double> {
        let rates = points.map(\.bpm)
        guard let low = rates.min(), let high = rates.max() else { return 60...180 }
        let span = max(12, high - low)
        let middle = (high + low) / 2
        return (middle - span * 0.64)...(middle + span * 0.64)
    }
}

struct SessionDetailView: View {
    let record: SessionRecord

    var body: some View {
        List {
            Section("Time in zone") {
                ForEach(record.zones) { zone in
                    HStack {
                        Circle().fill(Color(hex: zone.color)).frame(width: 8, height: 8)
                        Text(zone.name)
                        Text(zone.range).font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Text(Format.duration(zone.seconds)).monospacedDigit()
                    }
                }
            }
            Section("Session") {
                LabeledContent("Tracked", value: Format.duration(record.tracked))
                if let average = record.average { LabeledContent("Average heart rate", value: "\(Int(average)) bpm") }
                if let high = record.high, let low = record.low {
                    LabeledContent("High · Low", value: "\(Int(high)) · \(Int(low)) bpm")
                }
                if let kcal = record.kcal { LabeledContent("Estimated burn", value: "\(Int(kcal.rounded())) kcal") }
                if let load = record.load { LabeledContent("Training load", value: String(format: "%.1f pts", load)) }
                if record.changes.contains(where: { $0 != nil }) {
                    LabeledContent("Recovery · 1 min", value: Format.change(record.changes.first ?? nil))
                    LabeledContent("Recovery · 2 min", value: Format.change(record.changes.count > 1 ? record.changes[1] : nil))
                }
                if let source = record.sourceName { LabeledContent("Source", value: source) }
            }
        }
        .navigationTitle(record.endedDate.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
        .navigationBarTitleDisplayMode(.inline)
    }
}
