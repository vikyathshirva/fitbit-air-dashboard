import SwiftUI

struct ContentView: View {
    @ObservedObject var streamer: WorkoutStreamer

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "waveform.path.ecg")
                .font(.title2)
                .foregroundStyle(.red)
            Text(streamer.bpm.map { "\($0)" } ?? "--")
                .font(.system(size: 46, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(streamer.statusText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(streamer.isRunning ? "Stop" : "Start") {
                if streamer.isRunning { streamer.stop() } else { streamer.start() }
            }
            .tint(streamer.isRunning ? .gray : .red)
            .disabled(streamer.isBusy)
        }
        .padding(.horizontal)
        .animation(.default, value: streamer.bpm)
    }
}
