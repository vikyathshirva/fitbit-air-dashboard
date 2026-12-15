import ActivityKit
import Combine
import Foundation
import UIKit
import WebKit

/// Receives one-second live snapshots from the web app, keeps the screen awake
/// while a session records, and mirrors the session to a Live Activity so the
/// Lock Screen, StandBy and the Dynamic Island show BPM on the zone color.
///
/// JavaScript contract: window.pulseLive.post({type:'live', ...ContentState fields, source})
final class LiveBridge: NSObject, ObservableObject, WKScriptMessageHandler {
    private var activity: Activity<PulseActivityAttributes>?
    private var endTask: Task<Void, Never>?

    static let userScript = WKUserScript(
        source: """
        (() => {
          window.pulseLive = {
            post(message) { window.webkit.messageHandlers.pulseLive.postMessage(message); },
          };
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
    )

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        if type == "haptic" {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            return
        }
        guard type == "live", let snapshot = decode(body) else { return }
        UIApplication.shared.isIdleTimerDisabled = snapshot.recording
        Task { await mirror(snapshot, source: body["source"] as? String ?? "fitbit") }
    }

    private struct Snapshot: Decodable {
        var bpm: Int?
        var state: String
        var connected: Bool
        var zoneName: String
        var zoneColor: String
        var zones: [ZoneSlice]
        var recording: Bool
        var paused: Bool
        var tracked: Double
        var kcal: Double?
        var rest: PulseActivityAttributes.RestInfo?
    }

    private func decode(_ body: [String: Any]) -> Snapshot? {
        guard JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    @MainActor
    private func mirror(_ snapshot: Snapshot, source: String) async {
        let content = PulseActivityAttributes.ContentState(
            bpm: snapshot.bpm, state: snapshot.state, zoneName: snapshot.zoneName, zoneColor: snapshot.zoneColor,
            zones: snapshot.zones, recording: snapshot.recording, paused: snapshot.paused,
            tracked: snapshot.tracked, kcal: snapshot.kcal, rest: snapshot.rest, updated: Date())
        guard snapshot.connected else {
            await endActivity(with: content)
            return
        }
        endTask?.cancel()
        if let activity, activity.activityState == .active {
            await activity.update(ActivityContent(state: content, staleDate: Date().addingTimeInterval(30)))
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        // Clean up any activity left from a previous launch.
        for stale in Activity<PulseActivityAttributes>.activities {
            await stale.end(nil, dismissalPolicy: .immediate)
        }
        activity = try? Activity.request(
            attributes: PulseActivityAttributes(source: source),
            content: ActivityContent(state: content, staleDate: Date().addingTimeInterval(30)),
            pushType: nil)
    }

    @MainActor
    private func endActivity(with content: PulseActivityAttributes.ContentState) async {
        guard let activity else { return }
        self.activity = nil
        await activity.end(ActivityContent(state: content, staleDate: nil), dismissalPolicy: .after(Date().addingTimeInterval(60)))
    }
}
