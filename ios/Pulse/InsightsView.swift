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
                    if let analysis = model.analysis, analysis.strength == true || analysis.sets.count > 0 { strengthSection(analysis) }
                    recoverySection(model.recovery)
                    if let analysis = model.analysis {
                        analysisSection(analysis)
                        trainingSection(analysis)
                    }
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
                Toggle(isOn: Binding(get: { model.session.strength ?? false }, set: { _ in bridge.send("strength") })) {
                    Label("Sets mode", systemImage: "dumbbell")
                }
                if model.session.strength == true {
                    Button {
                        bridge.send("set")
                    } label: {
                        Label(model.session.setLabel ?? "Start set", systemImage: model.session.setActive == true ? "stop.circle" : "play.circle")
                            .foregroundStyle(model.session.setActive == true ? Color.red : Color.orange)
                    }
                }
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
                Text(model.previewing ? "Preview data. Connect a sensor to record a session." : "Connect a sensor, then start a session to record zones, calories and load. Sets mode adds set detection and a rest timer.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func strengthSection(_ analysis: AnalysisModel) -> some View {
        Section {
            if let rest = analysis.rest {
                HStack {
                    Image(systemName: rest.state == "ready" ? "checkmark.circle.fill" : rest.state == "working" ? "flame.fill" : "timer")
                        .foregroundStyle(rest.state == "ready" ? .green : rest.state == "working" ? .red : .orange)
                    Text(restText(rest)).monospacedDigit()
                }
            }
            LabeledContent("Sets", value: analysis.sets.count == 0 ? "—" : String(analysis.sets.count))
            if let peak = analysis.sets.averagePeak { LabeledContent("Average peak", value: "\(Int(peak)) bpm") }
            if let restAverage = analysis.sets.averageRest { LabeledContent("Average rest", value: Format.duration(restAverage)) }
            SetHighlights(sets: analysis.sets)
        } header: {
            Text("Sets and rest").textCase(nil)
        } footer: {
            Text("Sets are detected from the heart rate; Start set and End set override that early. Rest counts until you reach your rest target, set in the profile. Turn Sets mode off for walks and runs.")
        }
    }

    private func restText(_ rest: AnalysisModel.RestState) -> String {
        switch rest.state {
        case "working": return "Set \(rest.set) · \(Format.duration(rest.setElapsed ?? 0))" + (rest.peak.map { " · \(Int($0)) bpm" } ?? "")
        case "resting": return "Set \(rest.set) done · rest \(Format.duration(rest.restElapsed ?? 0)) → \(Int(rest.target)) bpm"
        case "ready": return "Ready for set \(rest.set + 1) · rested \(Format.duration(rest.restElapsed ?? 0))"
        default: return ""
        }
    }

    private func analysisSection(_ analysis: AnalysisModel) -> some View {
        Section {
            LabeledContent("Cardiac drift", value: analysis.drift.map { String(format: "%@%.1f%% over %d min", $0.percent > 0 ? "+" : "", $0.percent, Int($0.minutes)) } ?? "Needs 20 min")
            LabeledContent("Recovery constant", value: analysis.tau.map { "\(Int($0)) s" } ?? "—")
            LabeledContent("Beat intervals", value: beatText(analysis))
        } header: {
            Text("Session analysis").textCase(nil)
        }
    }

    private func beatText(_ analysis: AnalysisModel) -> String {
        guard let rr = analysis.rr else { return "Waiting for a reading" }
        if !rr { return analysis.rrSource == "watch" ? "Not provided by Apple Watch" : "Not sent by this sensor" }
        if let rmssd = analysis.hrv.rmssd { return "RMSSD \(Int(rmssd)) ms" }
        return "Received · collecting"
    }

    private func trainingSection(_ analysis: AnalysisModel) -> some View {
        Section {
            if let balance = analysis.balance {
                LabeledContent("Balance", value: balance.status + (balance.ratio.map { String(format: " · %.2f", $0) } ?? ""))
                LabeledContent("This week", value: String(format: "%.0f %@", balance.acute, balance.unit))
                LabeledContent("4-week average", value: String(format: "%.0f %@", balance.chronic, balance.unit))
            }
            if let mix = analysis.mix {
                MixRow(label: "Easy", value: mix.low, color: Color(hex: "#41c6ff"))
                MixRow(label: "Moderate", value: mix.moderate, color: Color(hex: "#45e7a4"))
                MixRow(label: "Hard", value: mix.high, color: Color(hex: "#ffb73e"))
            }
            if analysis.trends.sessions > 0 {
                LabeledContent("Max seen, 30 days", value: analysis.trends.maxSeen.map { "\(Int($0)) bpm" } ?? "—")
                if let tau = analysis.trends.averageTau { LabeledContent("Average recovery constant", value: "\(Int(tau)) s") }
                if let drift = analysis.trends.averageDrift { LabeledContent("Average drift", value: String(format: "%.1f%%", drift)) }
            } else if analysis.balance == nil {
                Text("Complete a few sessions to see your training balance and intensity mix.").font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Training · last 4 weeks").textCase(nil)
        } footer: {
            Text("Balance compares this week's load with the 4-week weekly average: 0.8 to 1.3 is steady, above 1.5 is a spike. Easy is Base and Zone 1, moderate is Zone 2, hard is Zone 3.")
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

/// Which set peaked highest, which recovered quickest, and how recovery drifted.
private struct SetHighlights: View {
    let sets: AnalysisModel.Sets

    var body: some View {
        if let highest = sets.highest, let peak = highest.peak {
            LabeledContent("Highest set", value: "Set \(highest.index) · \(Int(peak)) bpm")
        }
        if let quickest = sets.quickest, let seconds = quickest.seconds {
            LabeledContent("Quickest recovery", value: "Set \(quickest.index) · \(Format.duration(seconds))")
        }
        if let drift = sets.recoveryDrift, let percent = drift.percent {
            LabeledContent("Recovery drift", value: String(format: "%@%d%% · %@ → %@", percent > 0 ? "+" : "", Int(percent), Format.duration(drift.first), Format.duration(drift.last)))
        }
    }
}

private struct MixRow: View {
    let label: String
    let value: Double
    let color: Color

    var body: some View {
        HStack(spacing: 10) {
            Text(label).frame(width: 72, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule().fill(color).frame(width: proxy.size.width * CGFloat(min(1, max(0, value / 100))))
                }
            }
            .frame(height: 6)
            Text("\(Int(value))%").monospacedDigit().frame(width: 42, alignment: .trailing)
        }
        .font(.footnote)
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
    @State private var showReport = false

    var body: some View {
        List {
            if let series = record.series, series.count > 1 {
                Section {
                    SessionChart(series: series, starts: record.starts ?? [], sets: record.sets?.list ?? [])
                        .frame(height: 170)
                        .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 8, trailing: 12))
                } header: {
                    Text("Heart rate").textCase(nil)
                }
            }
            if let recovery = record.recovery, recovery.count > 1 {
                Section {
                    RecoveryChart(points: recovery.map { RecoveryPoint(elapsed: $0[0], bpm: $0[1], breakBefore: nil) })
                        .frame(height: 110)
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 4, trailing: 16))
                } header: {
                    Text("Recovery").textCase(nil)
                }
            }
            Section {
                Button {
                    showReport = true
                } label: {
                    Label("Report and PDF export", systemImage: "doc.richtext")
                }
            }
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
            if let sets = record.sets, let list = sets.list, !list.isEmpty {
                Section("Sets") {
                    ForEach(list) { entry in
                        HStack(alignment: .firstTextBaseline) {
                            Text("Set \(entry.index)").frame(width: 50, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(Int(entry.peak)) bpm peak · \(Format.duration(entry.duration))")
                                Text((entry.toTarget.map { "Ready in \(Format.duration($0))" } ?? "Rest target not reached")
                                     + (entry.rest.map { " · rest \(Format.duration($0))" } ?? ""))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if sets.highest?.index == entry.index { Image(systemName: "arrow.up.heart.fill").foregroundStyle(.red) }
                            if sets.quickest?.index == entry.index { Image(systemName: "bolt.fill").foregroundStyle(.green) }
                        }
                        .monospacedDigit()
                    }
                }
            }
            Section("Session") {
                LabeledContent("Mode", value: record.mode == "strength" ? "Strength" : "Cardio")
                LabeledContent("Tracked", value: Format.duration(record.tracked))
                if let average = record.average { LabeledContent("Average heart rate", value: "\(Int(average)) bpm") }
                if let high = record.high, let low = record.low {
                    LabeledContent("High · Low", value: "\(Int(high)) · \(Int(low)) bpm")
                }
                if let kcal = record.kcal { LabeledContent("Estimated burn", value: "\(Int(kcal.rounded())) kcal") }
                if let load = record.load { LabeledContent("Training load", value: String(format: "%.1f pts", load)) }
                if let sets = record.sets, sets.count > 0 {
                    LabeledContent("Sets", value: "\(sets.count) · peak \(Int(sets.averagePeak ?? 0)) · rest \(sets.averageRest.map(Format.duration) ?? "—")")
                    SetHighlights(sets: sets)
                }
                if let drift = record.drift { LabeledContent("Cardiac drift", value: String(format: "%@%.1f%%", drift > 0 ? "+" : "", drift)) }
                if let tau = record.tau { LabeledContent("Recovery constant", value: "\(Int(tau)) s") }
                if let rmssd = record.rmssd { LabeledContent("HRV (RMSSD)", value: "\(Int(rmssd)) ms") }
                if record.changes.contains(where: { $0 != nil }) {
                    LabeledContent("Recovery · 1 min", value: Format.change(record.changes.first ?? nil))
                    LabeledContent("Recovery · 2 min", value: Format.change(record.changes.count > 1 ? record.changes[1] : nil))
                }
                if let source = record.sourceName { LabeledContent("Source", value: source) }
            }
        }
        .navigationTitle(record.endedDate.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showReport) { ReportView(record: record) }
    }
}

/// Heart rate over a saved session with zone bands and set markers.
struct SessionChart: View {
    let series: [[Double?]]
    let starts: [Double]
    let sets: [AnalysisModel.SetEntry]
    private let colors = ["#ff4054", "#41c6ff", "#45e7a4", "#ffb73e"]

    private var points: [(t: Double, bpm: Double, segment: Int)] {
        var out: [(Double, Double, Int)] = []
        var segment = 0
        for pair in series {
            guard pair.count == 2, let t = pair[0] else { continue }
            guard let bpm = pair[1] else { segment += 1; continue }
            out.append((t, bpm, segment))
        }
        return out
    }

    var body: some View {
        let data = points
        let low = max(30, (data.map(\.bpm).min() ?? 60) - 8)
        let high = (data.map(\.bpm).max() ?? 160) + 8
        Chart {
            ForEach(Array(zip([low] + starts, starts + [high]).enumerated()), id: \.offset) { index, band in
                if band.1 > band.0 {
                    RectangleMark(yStart: .value("From", max(low, band.0)), yEnd: .value("To", min(high, band.1)))
                        .foregroundStyle(Color(hex: colors[min(index, 3)]).opacity(0.1))
                }
            }
            ForEach(Array(data.enumerated()), id: \.offset) { _, point in
                LineMark(x: .value("Seconds", point.t), y: .value("BPM", point.bpm), series: .value("Segment", point.segment))
                    .foregroundStyle(.red)
                    .lineStyle(StrokeStyle(lineWidth: 1.6))
            }
            ForEach(sets) { set in
                if let at = set.at {
                    RuleMark(x: .value("Set", at)).foregroundStyle(.orange.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        .annotation(position: .top, alignment: .leading) { Text("S\(set.index)").font(.system(size: 9)).foregroundStyle(.orange) }
                }
            }
        }
        .chartYScale(domain: low...high)
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { value in AxisGridLine(); AxisValueLabel { if let s = value.as(Double.self) { Text(Format.duration(s)) } } } }
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
    }
}
