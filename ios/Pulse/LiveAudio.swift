import AVFoundation
import Foundation

/// The chime that plays when the rest timer reaches the target. The audio
/// session is opened only for the chime, mixed with whatever else is playing,
/// and closed again afterwards; it sounds even with the ring switch off.
final class LiveAudio {
    private let engine = AVAudioEngine()
    private let chimePlayer = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1)!
    private var chimeBuffer: AVAudioPCMBuffer?
    private(set) var isRunning = false

    init() {
        engine.attach(chimePlayer)
        engine.connect(chimePlayer, to: engine.mainMixerNode, format: format)
        chimeBuffer = LiveAudio.chimeTone()
    }

    /// Two rising notes, about a second long.
    func chime() {
        guard let chimeBuffer else { return }
        run()
        guard isRunning else { return }
        chimePlayer.scheduleBuffer(chimeBuffer, at: nil, options: .interrupts)
        chimePlayer.play()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in self?.tearDown() }
    }

    private func run() {
        guard !isRunning else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            try engine.start()
            isRunning = true
        } catch {
            isRunning = false
        }
    }

    private func tearDown() {
        guard isRunning else { return }
        chimePlayer.stop()
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        isRunning = false
    }

    private static func chimeTone() -> AVAudioPCMBuffer? {
        let format = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1)!
        let notes: [(frequency: Double, start: Double, length: Double)] = [(880, 0, 0.28), (1174.66, 0.3, 0.6)]
        let total = 1.0
        let frames = AVAudioFrameCount(total * format.sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let data = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = frames
        for i in 0..<Int(frames) {
            let t = Double(i) / format.sampleRate
            var value = 0.0
            for note in notes where t >= note.start && t < note.start + note.length {
                let local = t - note.start
                let envelope = min(1, local / 0.01) * exp(-local * (note.length > 0.5 ? 4 : 9))
                value += sin(2 * .pi * note.frequency * local) * envelope
            }
            data[i] = Float(value * 0.4)
        }
        return buffer
    }
}
