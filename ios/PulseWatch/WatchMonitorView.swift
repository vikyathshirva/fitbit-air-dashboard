import SwiftUI

/// The monitor look, sized for the wrist: strands of light around the
/// number that fold and flare with each beat, and a sweep trace beneath.
/// Drawn at 30 frames a second from one shared beat clock.
struct WatchMonitorView: View {
    var bpm: Int?
    var zone: Color
    var accent: Bool
    @State private var clock = WatchBeatClock()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: bpm == nil)) { timeline in
            let elapsed = clock.advance(to: timeline.date.timeIntervalSinceReferenceDate, bpm: bpm)
            VStack(spacing: 2) {
                ZStack {
                    Canvas(rendersAsynchronously: true) { context, size in
                        drawRing(context, size: size)
                    }
                    Text(bpm.map { "\($0)" } ?? "--")
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .scaleEffect(1 + 0.04 * clock.beat)
                }
                .frame(height: 118)
                Canvas(rendersAsynchronously: true) { context, size in
                    clock.sweep.advance(phase: clock.phase, running: bpm != nil, elapsed: elapsed, width: Double(size.width), height: Double(size.height))
                    drawSweep(context, size: size)
                }
                .frame(height: 26)
            }
        }
    }

    private func drawRing(_ context: GraphicsContext, size: CGSize) {
        let centre = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) / 2 - 8
        let t = clock.time
        let beat = clock.beat
        let red = Color(red: 0.97, green: 0.09, blue: 0.16)
        for layer in 0..<3 {
            let phase = Double(layer) * 2.0944
            let colour = layer == 1 && accent ? zone : red
            for strand in 0..<4 {
                let offset = Double(strand) / 1.5 - 1
                var path = Path()
                for step in 0...72 {
                    let a = Double(step) / 72 * 2 * .pi
                    let arc = 3 * a + 0.68 * t + phase + 0.4 * sin(4 * a - t * 0.38)
                    let fold = 0.086 * sin(arc + offset * 1.45) + 0.081 * offset * cos(2 * a - t * 0.38 + phase) + 0.035 * sin(6 * a - t * 0.54 + phase + offset * 1.75)
                    let flow = 0.034 * sin(3 * a - t * 0.72) + 0.024 * sin(5 * a + t * 0.6)
                    let r = radius * (1 + flow + fold + beat * 0.033)
                    let point = CGPoint(x: centre.x + r * cos(a), y: centre.y - r * sin(a))
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.closeSubpath()
                context.stroke(path, with: .color(colour.opacity(0.35 + 0.25 * beat)), lineWidth: 1)
            }
        }
        let glow = Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
        context.stroke(glow, with: .color(red.opacity(0.18 + 0.3 * beat)), lineWidth: 6 + 4 * beat)
    }

    private func drawSweep(_ context: GraphicsContext, size: CGSize) {
        guard bpm != nil else { return }
        let path = clock.sweep.path()
        let line = Color(red: 1, green: 0.17, blue: 0.25)
        context.stroke(path, with: .color(line.opacity(0.25)), lineWidth: 4)
        context.stroke(path, with: .color(line), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        if let y = clock.sweep.headY() {
            let x = Double(clock.sweep.headColumn)
            context.fill(Path(ellipseIn: CGRect(x: x - 2, y: y - 2, width: 4, height: 4)), with: .color(.white))
        }
    }
}

final class WatchBeatClock {
    private(set) var time = 0.0
    private(set) var phase = 0.0
    private(set) var beat = 0.0
    private var last: TimeInterval?
    let sweep = WatchSweep()

    func advance(to now: TimeInterval, bpm: Int?) -> Double {
        let elapsed = last.map { min(0.1, now - $0) } ?? 0
        last = now
        time += elapsed
        if let bpm, bpm > 0 {
            phase = (phase + elapsed * Double(bpm) / 60).truncatingRemainder(dividingBy: 10_000)
            let x = (phase.truncatingRemainder(dividingBy: 1) - 0.1) / 0.105
            beat = exp(-x * x)
        } else {
            beat = 0
        }
        return elapsed
    }
}

/// The monitor sweep: one column per point, a gap ahead of the head.
final class WatchSweep {
    private var columns: [Double] = []
    private var head = 0.0
    private var lastPhase: Double?
    private(set) var headColumn = 0

    func advance(phase: Double, running: Bool, elapsed: Double, width: Double, height: Double) {
        let count = max(2, Int(width.rounded(.up)))
        if columns.count != count { columns = [Double](repeating: .nan, count: count); head = 0; lastPhase = nil }
        guard running else { columns = [Double](repeating: .nan, count: count); lastPhase = nil; return }
        if lastPhase == nil { lastPhase = phase }
        let beats = phase - lastPhase!
        let distance = min(elapsed * max(60, width / 2.8), Double(count - 1))
        let steps = max(1, Int(distance.rounded(.up)))
        for i in 1...steps {
            let fraction = Double(i) / Double(steps)
            let at = lastPhase! + beats * fraction
            let column = Int((head + distance * fraction).rounded(.down)) % count
            columns[column] = height / 2 - height * 0.38 * WatchSweep.pulseShape(at)
        }
        head = (head + distance).truncatingRemainder(dividingBy: Double(count))
        lastPhase = phase
        headColumn = Int(head.rounded(.down))
        for i in 1...12 { columns[(headColumn + i) % count] = .nan }
    }

    func path() -> Path {
        var path = Path()
        var pen = false
        for (x, y) in columns.enumerated() {
            if y.isNaN { pen = false; continue }
            if pen { path.addLine(to: CGPoint(x: Double(x), y: y)) } else { path.move(to: CGPoint(x: Double(x), y: y)) }
            pen = true
        }
        return path
    }

    func headY() -> Double? {
        guard headColumn < columns.count, !columns[headColumn].isNaN else { return nil }
        return columns[headColumn]
    }

    static func pulseShape(_ phase: Double) -> Double {
        let x = phase - (phase + 0.5).rounded(.down)
        func bell(_ c: Double, _ w: Double) -> Double { exp(-pow((x - c) / w, 2)) }
        return 0.126 * bell(-0.19, 0.064) - 0.14 * bell(-0.04, 0.022) + bell(0, 0.019) - 0.37 * bell(0.036, 0.03) + 0.23 * bell(0.25, 0.1)
    }
}
