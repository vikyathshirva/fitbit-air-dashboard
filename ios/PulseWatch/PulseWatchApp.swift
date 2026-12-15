import HealthKit
import SwiftUI
import WatchKit

@main
struct PulseWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            ContentView(streamer: delegate.streamer)
        }
    }
}

/// Receives the launch request from the iPhone app and starts streaming at once.
final class WatchDelegate: NSObject, WKApplicationDelegate {
    let streamer = WorkoutStreamer()

    func applicationDidFinishLaunching() {
        streamer.activateConnectivity()
    }

    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        streamer.start(with: workoutConfiguration)
    }
}
