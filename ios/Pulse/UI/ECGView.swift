import SwiftUI

/// A monitor-style ECG trace generated from the current heart rate.
///
/// The waveform is synthetic (P, QRS and T shapes timed from BPM) and sweeps
/// left to right with an erase bar, as on a bedside monitor. It does not show
/// an electrical ECG from the sensor. `onBeat` fires at each R peak so a beeper
/// and the heart animation can follow the same clock.
struct ECGView: View {
    var bpm: Int?
    var color: Color = .red
    var secondsAcross: Double = 4
    var onBeat: (() -> Void)?

    @State private var model = ECGModel()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { context in
            Canvas(rendersAsynchronously: true) { canvas, size in
                model.advance(to: context.date.timeIntervalSinceReferenceDate, bpm: bpm, onBeat: onBeat)
                draw(in: canvas, size: size)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(in canvas: GraphicsContext, size: CGSize) {
        let points = model.points
        guard points.count > 1 else { return }
        let midY = size.height / 2
        let amplitude = size.height * 0.42
        let xPerSecond = size.width / secondsAcross
        let head = model.head
        // Sweep: the trace is drawn from the oldest sample up to the head;
        // the gap after the head is the erase bar.
        var path = Path()
        var glow = Path()
        var lastX: CGFloat = -1
        for sample in points {
            let x = CGFloat(sample.sweep) * xPerSecond
            let y = midY - CGFloat(sample.value) * amplitude
            if lastX < 0 || x < lastX {
                path.move(to: CGPoint(x: x, y: y))
                glow.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
                glow.addLine(to: CGPoint(x: x, y: y))
            }
            lastX = x
        }
        var soft = canvas
        soft.addFilter(.blur(radius: 6))
        soft.stroke(glow, with: .color(color.opacity(0.45)), lineWidth: 5)
        var sharp = canvas
        sharp.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        let headX = CGFloat(head) * xPerSecond
        let headY = midY - CGFloat(points.last?.value ?? 0) * amplitude
        sharp.fill(Path(ellipseIn: CGRect(x: headX - 3, y: headY - 3, width: 6, height: 6)), with: .color(.white))
    }
}

/// Keeps the sweep position and beat phase between frames.
final class ECGModel {
    struct Sample { let sweep: Double; let value: Double }
    private(set) var points: [Sample] = []
    private(set) var head: Double = 0
    private var lastTime: TimeInterval?
    private var phase: Double = 0
    private var beatFired = false
    let secondsAcross: Double = 4
    private let eraseGap = 0.18

    func advance(to time: TimeInterval, bpm: Int?, onBeat: (() -> Void)?) {
        guard let last = lastTime else {
            lastTime = time
            return
        }
        let elapsed = min(0.1, time - last)
        lastTime = time
        let rate = Double(bpm ?? 0)
        let step = 1.0 / 240
        var remaining = elapsed
        while remaining > 0 {
            let dt = min(step, remaining)
            remaining -= dt
            head += dt
            if head >= secondsAcross { head -= secondsAcross }
            var value = 0.0
            if rate > 0 {
                phase += dt * rate / 60
                if phase >= 1 {
                    phase -= 1
                    beatFired = false
                }
                value = ECGModel.waveform(phase)
                if !beatFired && phase >= 0.39 {
                    beatFired = true
                    onBeat?()
                }
            } else {
                value = 0.012 * sin(head * 9)
            }
            points.removeAll { abs($0.sweep - head) < eraseGap || ($0.sweep > head && $0.sweep - head < eraseGap) }
            points.append(Sample(sweep: head, value: value))
        }
        // Keep one screen of samples: anything the sweep has overwritten is gone.
        if points.count > 240 * Int(secondsAcross) + 10 {
            points.removeFirst(points.count - (240 * Int(secondsAcross) + 10))
        }
        points.sort { $0.sweep < $1.sweep }
    }

    /// Normalised PQRST shape over one beat (0...1). Timings follow a resting
    /// lead II appearance and compress as the beat fraction does.
    static func waveform(_ t: Double) -> Double {
        func bump(_ centre: Double, _ width: Double, _ height: Double) -> Double {
            let d = (t - centre) / width
            return height * exp(-d * d)
        }
        var v = 0.0
        v += bump(0.16, 0.030, 0.12)      // P
        v -= bump(0.355, 0.009, 0.14)     // Q
        v += bump(0.385, 0.011, 1.0)      // R
        v -= bump(0.415, 0.010, 0.28)     // S
        v += bump(0.62, 0.050, 0.26)      // T
        return v
    }
}
