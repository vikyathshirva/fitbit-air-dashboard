import AVFoundation
import Foundation
import MediaPlayer

/// Sound for the app: a silent loop that keeps an audio session active while
/// a sensor is connected, and the chime that plays when the rest timer reaches the
/// target. iOS does not count widget reloads against their daily budget while
/// the app has an active audio session, which is what lets the Pulse widget
/// refresh every few seconds with the phone locked. Playback is mixed with
/// whatever else is playing and the chime sounds even with the ring switch off.
final class LiveAudio {
    private let engine = AVAudioEngine()
    private let silence = AVAudioPlayerNode()
    private let chimePlayer = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1)!
    private var silentBuffer: AVAudioPCMBuffer?
    private var chimeBuffer: AVAudioPCMBuffer?
    private var keepAlive = false
    private var chiming = false
    private(set) var isRunning = false
    /// True when Pulse is the Now Playing app: nothing else was playing when
    /// the session began, so it took the audio focus. WidgetKit refreshes the
    /// widget on request for the Now Playing app; a mixed-in session is only
    /// exempt from the budget and may still be delayed.
    private(set) var isNowPlaying = false
    private var commandsReady = false

    init() {
        engine.attach(silence)
        engine.attach(chimePlayer)
        engine.connect(silence, to: engine.mainMixerNode, format: format)
        engine.connect(chimePlayer, to: engine.mainMixerNode, format: format)
        silence.volume = 0
        if let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 22_050) {
            buffer.frameLength = 22_050
            silentBuffer = buffer
        }
        chimeBuffer = LiveAudio.chimeTone()
    }

    /// Keeps the session active until `stop()`.
    func start() {
        keepAlive = true
        run()
    }

    func stop() {
        keepAlive = false
        if !chiming { tearDown() }
    }

    /// Two rising notes, about a second long.
    func chime() {
        guard let chimeBuffer else { return }
        run()
        guard isRunning else { return }
        chiming = true
        chimePlayer.scheduleBuffer(chimeBuffer, at: nil, options: .interrupts)
        chimePlayer.play()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            guard let self else { return }
            self.chiming = false
            if !self.keepAlive { self.tearDown() }
        }
    }

    /// Shown on the Lock Screen and in Control Center while Pulse is Now Playing.
    func showNowPlaying(title: String, detail: String) {
        guard isNowPlaying else { return }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        guard info[MPMediaItemPropertyTitle] as? String != title || info[MPMediaItemPropertyArtist] as? String != detail else { return }
        info[MPMediaItemPropertyTitle] = title
        info[MPMediaItemPropertyArtist] = detail
        info[MPNowPlayingInfoPropertyIsLiveStream] = true
        info[MPNowPlayingInfoPropertyPlaybackRate] = 1.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func run() {
        guard !isRunning, let silentBuffer else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            // Take the audio focus only when nothing else is playing, so music
            // and podcasts keep going; otherwise mix in quietly.
            let exclusive = keepAlive && !session.isOtherAudioPlaying
            try session.setCategory(.playback, mode: .default, options: exclusive ? [] : [.mixWithOthers])
            try session.setActive(true)
            try engine.start()
            silence.scheduleBuffer(silentBuffer, at: nil, options: .loops)
            silence.play()
            isRunning = true
            isNowPlaying = exclusive
            if exclusive {
                prepareCommands()
                showNowPlaying(title: "Pulse", detail: "Heart rate session")
            }
        } catch {
            isRunning = false
            isNowPlaying = false
        }
    }

    private func prepareCommands() {
        guard !commandsReady else { return }
        commandsReady = true
        let center = MPRemoteCommandCenter.shared()
        for command in [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand] {
            command.isEnabled = true
            command.addTarget { _ in .success }
        }
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
    }

    private func tearDown() {
        guard isRunning else { return }
        silence.stop()
        chimePlayer.stop()
        engine.stop()
        if isNowPlaying { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        isRunning = false
        isNowPlaying = false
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
