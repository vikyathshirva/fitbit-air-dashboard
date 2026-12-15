import AVFoundation
import Foundation

/// Plays the short monitor beep that accompanies each R peak.
/// Uses the ambient audio category so the ring/silent switch mutes it.
final class Beeper {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var buffer: AVAudioPCMBuffer?
    private(set) var isRunning = false

    init() {
        engine.attach(player)
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        engine.connect(player, to: engine.mainMixerNode, format: format)
        buffer = Beeper.tone(frequency: 880, duration: 0.07, format: format)
    }

    func start() {
        guard !isRunning else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
            player.play()
            isRunning = true
        } catch {
            isRunning = false
        }
    }

    func stop() {
        guard isRunning else { return }
        player.stop()
        engine.stop()
        isRunning = false
    }

    func beep() {
        guard isRunning, let buffer else { return }
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
    }

    private static func tone(frequency: Double, duration: Double, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(duration * format.sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let data = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = frames
        for i in 0..<Int(frames) {
            let t = Double(i) / format.sampleRate
            // Fast attack, exponential decay, like a monitor's piezo.
            let envelope = min(1, t / 0.004) * exp(-t * 38)
            data[i] = Float(sin(2 * .pi * frequency * t) * envelope * 0.35)
        }
        return buffer
    }
}
