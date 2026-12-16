import Combine
import Foundation
import HealthKit
import WatchConnectivity
import WebKit

/// Streams heart rate from the Pulse watch app into the web view.
///
/// JavaScript contract (the injected `userScript` defines both sides):
///   window.pulseWatch            EventTarget with start(): Promise, stop(), available
///   events: 'reading' {bpm, contact}, 'lost' {message}, 'availability' {available}
/// Native calls window.__pulseWatch.resolve(id) / reject(id, message) /
/// value(bpm, contact) / lost(message) / availability(bool).
/// Keys shared with the watch app. Keep in sync with ios/PulseWatch/WorkoutStreamer.swift.
enum HeartRateMessage {
    static let command = "command"
    static let start = "start"
    static let stop = "stop"
    static let state = "state"
    static let streaming = "streaming"
    static let stopped = "stopped"
    static let bpm = "bpm"
    static let reason = "reason"
}

final class WatchBridge: NSObject, ObservableObject, WKScriptMessageHandler, WCSessionDelegate {
    weak var webView: WKWebView?
    private let store = HKHealthStore()
    private var startRequest: Int?
    private var startTimeout: DispatchWorkItem?
    private var streaming = false

    static let userScript = WKUserScript(
        source: """
        (() => {
          const pending = new Map();
          let next = 0;
          const post = (body) => window.webkit.messageHandlers.pulseWatch.postMessage(body);
          const watch = new EventTarget();
          watch.available = false;
          watch.start = () => new Promise((ok, no) => {
            const id = ++next;
            pending.set(id, { ok, no });
            post({ type: 'start', id });
          });
          watch.stop = () => post({ type: 'stop' });
          const emit = (name, detail) => watch.dispatchEvent(new CustomEvent(name, { detail }));
          window.__pulseWatch = {
            resolve(id) { pending.get(id)?.ok(); pending.delete(id); },
            reject(id, message) { pending.get(id)?.no(new Error(message)); pending.delete(id); },
            value(bpm, contact) { emit('reading', { bpm, contact }); },
            lost(message) { emit('lost', { message }); },
            availability(available) { watch.available = available; emit('availability', { available }); },
          };
          window.pulseWatch = watch;
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
    )

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: Web view → native

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "start":
            start(requestID: body["id"] as? Int)
        case "stop":
            stop()
        default:
            break
        }
    }

    private func start(requestID: Int?) {
        guard let requestID else { return }
        guard WCSession.isSupported(), HKHealthStore.isHealthDataAvailable() else {
            reject(requestID, "This device cannot connect to an Apple Watch.")
            return
        }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired else {
            reject(requestID, "Pair an Apple Watch with this iPhone to use it as a heart rate source.")
            return
        }
        guard session.isWatchAppInstalled else {
            reject(requestID, "Install Pulse on your Apple Watch from the Watch app, then try again.")
            return
        }
        startRequest = requestID
        armTimeout()
        // Launch the watch app with a workout configuration. The watch app's
        // handle(workoutConfiguration:) starts streaming immediately.
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .other
        configuration.locationType = .unknown
        store.startWatchApp(with: configuration) { [weak self] started, _ in
            DispatchQueue.main.async {
                guard let self, self.startRequest == requestID else { return }
                // If the watch app was already open, startWatchApp may report an error.
                // Fall back to a direct message so an open app also starts streaming.
                if !started || WCSession.default.isReachable {
                    WCSession.default.sendMessage([HeartRateMessage.command: HeartRateMessage.start],
                                                  replyHandler: nil, errorHandler: nil)
                }
            }
        }
    }

    private func stop() {
        startTimeout?.cancel()
        startRequest = nil
        streaming = false
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let payload = [HeartRateMessage.command: HeartRateMessage.stop]
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        } else {
            WCSession.default.transferUserInfo(payload)
        }
    }

    private func armTimeout() {
        startTimeout?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let id = self.startRequest else { return }
            self.startRequest = nil
            self.reject(id, "Your Apple Watch did not respond. Open Pulse on the watch, then try again.")
        }
        startTimeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 25, execute: work)
    }

    // MARK: Native → watch

    /// Today's picture for the watch's pages; replaced each time, latest wins.
    func pushContext(_ context: [String: Any]) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else { return }
        try? WCSession.default.updateApplicationContext(context)
    }

    /// A cue the watch should show and buzz for right now.
    func nudge(_ payload: [String: Any]) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        } else {
            WCSession.default.transferUserInfo(payload)
        }
    }

    // MARK: Native → web view

    private func reject(_ id: Int, _ message: String) {
        call("window.__pulseWatch.reject(\(id), \(quoted(message)))")
    }

    private func quoted(_ text: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [text])
        let array = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return String(array.dropFirst().dropLast())
    }

    private func call(_ javascript: String) {
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript(javascript)
        }
    }

    private func publishAvailability() {
        let session = WCSession.default
        let available = WCSession.isSupported() && session.activationState == .activated
            && session.isPaired && session.isWatchAppInstalled
        call("window.__pulseWatch.availability(\(available))")
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        publishAvailability()
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        publishAvailability()
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        // The watch app answers a pending start as soon as it becomes reachable.
        if startRequest != nil, session.isReachable {
            session.sendMessage([HeartRateMessage.command: HeartRateMessage.start],
                                replyHandler: nil, errorHandler: nil)
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handle(message)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        handle(userInfo)
    }

    private func handle(_ message: [String: Any]) {
        DispatchQueue.main.async { [self] in
            if message[HeartRateMessage.command] as? String == "logSet" {
                NotificationCenter.default.post(name: .companionWatchLogSet, object: nil, userInfo: ["reps": message["reps"] as Any, "weight": message["weight"] as Any])
                return
            }
            if let state = message[HeartRateMessage.state] as? String {
                switch state {
                case HeartRateMessage.streaming:
                    streaming = true
                    if let id = startRequest {
                        startTimeout?.cancel()
                        startRequest = nil
                        call("window.__pulseWatch.resolve(\(id))")
                    }
                case HeartRateMessage.stopped:
                    let reason = message[HeartRateMessage.reason] as? String
                    if let id = startRequest {
                        startTimeout?.cancel()
                        startRequest = nil
                        reject(id, reason ?? "Your Apple Watch could not start a heart rate session.")
                    } else if streaming {
                        call("window.__pulseWatch.lost(\(quoted(reason ?? "Your Apple Watch stopped sharing heart rate.")))")
                    }
                    streaming = false
                default:
                    break
                }
            }
            if let bpm = message[HeartRateMessage.bpm] as? Int, bpm > 0, bpm < 400 {
                if let id = startRequest {
                    // Readings imply the stream is live even if the state message was lost.
                    startTimeout?.cancel()
                    startRequest = nil
                    streaming = true
                    call("window.__pulseWatch.resolve(\(id))")
                }
                if streaming { call("window.__pulseWatch.value(\(bpm), true)") }
            }
        }
    }
}
