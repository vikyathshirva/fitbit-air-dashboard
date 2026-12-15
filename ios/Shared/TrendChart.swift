import SwiftUI

/// A point of the session trend: seconds since the start and the BPM, nil for a gap.
struct HistoryPoint: Codable, Hashable {
    var at: Double
    var bpm: Int?

    init(at: Double, bpm: Int?) {
        self.at = at
        self.bpm = bpm
    }

    // Encoded by the web app as [seconds, bpm] with null for a gap.
    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        at = try container.decode(Double.self)
        bpm = try container.decodeIfPresent(Int.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(at)
        try container.encode(bpm)
    }
}

struct LiveHistory: Codable, Hashable {
    var span: Double
    var points: [HistoryPoint]
}

/// Heart rate over time for the widget: the whole session while recording,
/// otherwise the last minute. Zone boundaries show as faint lines, the line is
/// colored by the zone it runs through, and the latest reading has a dot.
struct TrendChart: View {
    var points: [HistoryPoint]
    var span: Double
    var zones: [ZoneSlice] = []
    var accent: Color = .white
    var line: Color = .white

    private var readings: [HistoryPoint] { points.filter { $0.bpm != nil } }

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            let width = Double(size.width), height = Double(size.height)
            let values = readings.compactMap(\.bpm)
            guard width > 1, height > 1, values.count >= 2 else { return }
            let inset = 3.0
            let low = Double(values.min()!), high = Double(values.max()!)
            let pad = max(4, (high - low) * 0.15)
            let bottom = low - pad, top = high + pad
            func x(_ at: Double) -> Double { inset + (at / max(span, 1)) * (width - inset * 2) }
            func y(_ bpm: Double) -> Double { inset + (1 - (bpm - bottom) / (top - bottom)) * (height - inset * 2) }

            // Zone floors that fall inside the range.
            for zone in zones {
                guard let start = Double(zone.range.components(separatedBy: CharacterSet.decimalDigits.inverted).first { !$0.isEmpty } ?? ""),
                      start > bottom, start < top else { continue }
                var rule = Path()
                rule.move(to: CGPoint(x: inset, y: y(start)))
                rule.addLine(to: CGPoint(x: width - inset, y: y(start)))
                context.stroke(rule, with: .color(Color(hex: zone.color).opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }

            var path = Path()
            var fill = Path()
            var pen = false
            var firstX = 0.0, lastX = 0.0
            for point in points {
                guard let bpm = point.bpm else { pen = false; continue }
                let at = CGPoint(x: x(point.at), y: y(Double(bpm)))
                if pen {
                    path.addLine(to: at)
                    fill.addLine(to: at)
                } else {
                    if !fill.isEmpty {
                        fill.addLine(to: CGPoint(x: lastX, y: height))
                        fill.closeSubpath()
                    }
                    path.move(to: at)
                    fill.move(to: CGPoint(x: at.x, y: height))
                    fill.addLine(to: at)
                    firstX = at.x
                }
                lastX = at.x
                pen = true
            }
            if !fill.isEmpty {
                fill.addLine(to: CGPoint(x: lastX, y: height))
                fill.closeSubpath()
            }
            _ = firstX
            context.fill(fill, with: .linearGradient(Gradient(colors: [accent.opacity(0.35), accent.opacity(0.02)]),
                                                     startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: height)))
            context.stroke(path, with: .color(line), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            if let last = readings.last, let bpm = last.bpm {
                let at = CGPoint(x: x(last.at), y: y(Double(bpm)))
                context.fill(Path(ellipseIn: CGRect(x: at.x - 5, y: at.y - 5, width: 10, height: 10)), with: .color(accent.opacity(0.4)))
                context.fill(Path(ellipseIn: CGRect(x: at.x - 2.5, y: at.y - 2.5, width: 5, height: 5)), with: .color(line))
            }
        }
    }
}

extension TrendChart {
    /// The last minute as trend points, from one BPM per second (0 = gap).
    static func points(fromTrace trace: [Int]) -> (points: [HistoryPoint], span: Double) {
        let points = trace.enumerated().map { HistoryPoint(at: Double($0.offset), bpm: $0.element > 0 ? $0.element : nil) }
        return (points, Double(max(trace.count - 1, 1)))
    }
}

extension LiveState {
    /// Points for the trend: the session so far, or the last minute of readings.
    var trend: (points: [HistoryPoint], span: Double) {
        if let history, history.points.count >= 2 { return (history.points, history.span) }
        return TrendChart.points(fromTrace: trace)
    }

    var high: Int? { trend.points.compactMap(\.bpm).max() }
    var low: Int? { trend.points.compactMap(\.bpm).min() }
}
