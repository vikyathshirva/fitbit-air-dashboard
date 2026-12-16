import ActivityKit
import Combine
import Foundation
import UIKit
import WebKit
import WidgetKit

/// Receives one-second live snapshots from the web app, keeps the screen awake
/// while a session records, and mirrors the session to a Live Activity so the
/// Lock Screen, StandBy and the Dynamic Island show BPM on the zone color.
///
/// JavaScript contract: window.pulseLive.post({type:'live', ...ContentState fields, source})
final class LiveBridge: NSObject, ObservableObject, WKScriptMessageHandler {
    private var activity: Activity<PulseActivityAttributes>?
    private var endTask: Task<Void, Never>?
    private var lastRest: PulseActivityAttributes.RestInfo?
    private var setStarted: Date?
    private var lastWidgetReload = Date.distantPast
    private var lastWidgetLive = false
    private let audio = LiveAudio()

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
            audio.chime()
            return
        }
        guard type == "live", let snapshot = decode(body) else { return }
        UIApplication.shared.isIdleTimerDisabled = snapshot.recording
        trackSets(snapshot.rest)
        WatchContext.shared.updateLive(zoneName: snapshot.zoneName, zoneColor: snapshot.zoneColor, recording: snapshot.recording, tracked: snapshot.tracked, kcal: snapshot.kcal)
        UserDefaults.standard.set(["mode": snapshot.restMode ?? "adaptive", "cap": snapshot.restCap ?? 150, "target": snapshot.restTarget ?? 110], forKey: "companion.restSettings")
        NotificationCenter.default.post(name: .companionLive, object: nil, userInfo: [
            "bpm": snapshot.bpm as Any, "recording": snapshot.recording, "paused": snapshot.paused, "connected": snapshot.connected,
            "restState": snapshot.rest?.state as Any, "restSet": snapshot.rest?.set as Any, "restTarget": snapshot.rest?.target as Any,
            "restElapsed": snapshot.rest?.elapsed as Any, "restPeak": snapshot.rest?.peak as Any, "maximum": snapshot.maximum as Any,
            "strength": snapshot.strength ?? (snapshot.rest != nil),
        ])
        share(snapshot)
        Task { await mirror(snapshot, source: body["source"] as? String ?? "fitbit") }
    }

    /// Writes the snapshot for the widgets and asks them to redraw. Reloads are
    /// free while the app is in the foreground or has an active audio session,
    /// which it keeps while connected, so refresh every few seconds then. Otherwise they count against the daily budget (roughly 40 to 70),
    /// so space them out and always reload on connect and disconnect.
    private func share(_ snapshot: Snapshot) {
        if snapshot.connected { audio.start() } else { audio.stop() }
        if let bpm = snapshot.bpm {
            let zone = snapshot.zoneName.isEmpty ? snapshot.state : snapshot.zoneName
            audio.showNowPlaying(title: "\(bpm) bpm · \(zone)", detail: snapshot.recording ? "Pulse · " + PulseFormat.duration(snapshot.tracked) : "Pulse")
        }
        let free = UIApplication.shared.applicationState == .active || audio.isRunning
        let interval: TimeInterval = free ? 3 : 90
        LiveState(bpm: snapshot.bpm, connected: snapshot.connected, status: snapshot.state,
                  zoneName: snapshot.zoneName, zoneColor: snapshot.zoneColor, zones: snapshot.zones,
                  recording: snapshot.recording, paused: snapshot.paused, tracked: snapshot.tracked,
                  kcal: snapshot.kcal, rest: snapshot.rest, trace: snapshot.trace ?? [],
                  beats: snapshot.beats ?? 0, tick: snapshot.tick ?? 0, refresh: interval,
                  history: snapshot.history, updated: Date()).save()
        let edge = snapshot.connected != lastWidgetLive
        lastWidgetLive = snapshot.connected
        guard edge || Date().timeIntervalSince(lastWidgetReload) >= interval else { return }
        lastWidgetReload = Date()
        WidgetCenter.shared.reloadTimelines(ofKind: LiveState.widgetKind)
    }

    /// A set that just ended, or a rest that reached its target, for the Train tab.
    private func trackSets(_ rest: PulseActivityAttributes.RestInfo?) {
        defer { lastRest = rest }
        guard let rest else { setStarted = nil; return }
        if rest.state == "working", lastRest?.state != "working" { setStarted = Date() }
        if rest.state != "working", lastRest?.state == "working" {
            let duration = setStarted.map { Int(Date().timeIntervalSince($0).rounded()) }
            NotificationCenter.default.post(name: .companionSetEnded, object: nil,
                                            userInfo: ["index": rest.set, "peak": rest.peak as Any, "duration": duration as Any])
        }
        if rest.state == "ready", lastRest?.state == "resting", let elapsed = rest.elapsed {
            NotificationCenter.default.post(name: .companionRestReady, object: nil, userInfo: ["toTarget": elapsed])
        }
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
        var maximum: Int?
        var strength: Bool?
        var restMode: String?
        var restCap: Int?
        var restTarget: Int?
        var trace: [Int]?
        var beats: Double?
        var tick: Int?
        var history: LiveHistory?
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
            tracked: snapshot.tracked, kcal: snapshot.kcal, rest: snapshot.rest,
            trace: snapshot.trace ?? [], beats: snapshot.beats ?? 0, tick: snapshot.tick ?? 0, updated: Date())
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
