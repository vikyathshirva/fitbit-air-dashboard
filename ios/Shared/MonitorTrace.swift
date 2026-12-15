import SwiftUI

/// Bedside-monitor sweep drawn from one-second BPM readings: a stylised PQRST
/// complex per beat, the pen moving left to right and erasing a gap ahead of
/// itself. It has no animation of its own; the Live Activity redraws it with
/// every one-second update, which moves the head one step along.
struct MonitorTrace: View {
    var trace: [Int]           // oldest first, 0 where there was no reading
    var beats: Double          // beat count at the newest entry
    var tick: Int              // entries so far; drives the head position
    var window: Double = 4     // seconds across the width, about a monitor's 25 mm/s
    var line: Color = .white
    var glow: Color = .white

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            let width = Double(size.width), height = Double(size.height)
            guard width > 1, !trace.isEmpty else { return }
            let count = trace.count
            let pxPerSecond = width / window
            let headX = (Double(tick).truncatingRemainder(dividingBy: window) / window * width).rounded()
            let gap = min(max(width * 0.07, 16), 48)
            let center = height / 2
            let amplitude = height * 0.36

            // Beats between the head and the start of each earlier second.
            var cumulative = [Double](repeating: 0, count: count + 1)
            for i in 0..<count { cumulative[i + 1] = cumulative[i] + Double(trace[count - 1 - i]) / 60 }

            func sample(secondsBack t: Double) -> Double? {
                let index = Int(t)
                guard index < count else { return nil }
                let bpm = trace[count - 1 - index]
                guard bpm > 0 else { return nil }
                let phase = beats - cumulative[index] - (t - Double(index)) * Double(bpm) / 60
                let baseline = 0.011 * sin(18 * phase) + 0.006 * sin(31.5 * phase)
                return center - amplitude * (MonitorTrace.pulseShape(phase) + baseline)
            }

            var path = Path()
            var pen = false
            var x = 0.0
            while x <= width {
                var ahead = x - headX
                if ahead < 0 { ahead += width }
                if ahead > 0 && ahead <= gap {
                    pen = false
                } else if let y = sample(secondsBack: (ahead == 0 ? 0 : width - ahead) / pxPerSecond) {
                    if pen { path.addLine(to: CGPoint(x: x, y: y)) } else { path.move(to: CGPoint(x: x, y: y)) }
                    pen = true
                } else {
                    pen = false
                }
                x += 0.5
            }

            let style = StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)
            context.stroke(path, with: .color(glow.opacity(0.09)), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
            context.stroke(path, with: .color(line), style: style)

            // The drawing point: a hot dot with a halo.
            if let headY = sample(secondsBack: 0) {
                let halo = CGRect(x: headX - 6, y: headY - 6, width: 12, height: 12)
                context.fill(Path(ellipseIn: halo), with: .color(glow.opacity(0.45)))
                let dot = CGRect(x: headX - 2.4, y: headY - 2.4, width: 4.8, height: 4.8)
                context.fill(Path(ellipseIn: dot), with: .color(line))
            }
        }
    }

    /// One beat per unit of phase: P, Q, R, S and T as Gaussian bumps, the same
    /// shape the web monitor draws.
    static func pulseShape(_ phase: Double) -> Double {
        let x = phase - (phase + 0.5).rounded(.down)
        func bell(_ center: Double, _ width: Double) -> Double { exp(-pow((x - center) / width, 2)) }
        let k = 1.3
        return 0.126 * bell(-0.19, 0.049 * k)
            - 0.14 * bell(-0.04, 0.017 * k)
            + bell(0, 0.0145 * k)
            - 0.37 * bell(0.036, 0.023 * k)
            + 0.23 * bell(0.25, 0.077 * k)
    }
}
