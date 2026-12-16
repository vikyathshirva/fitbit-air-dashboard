import Combine
import Foundation
import HealthKit
import WatchConnectivity

/// Runs a HealthKit workout session so the watch samples heart rate every
/// second, and forwards each reading to the iPhone over WatchConnectivity.
/// The session is discarded on stop: Pulse does not write workouts to Health.
final class WorkoutStreamer: NSObject, ObservableObject {
    @Published private(set) var bpm: Int?
    @Published private(set) var isRunning = false
    @Published private(set) var isBusy = false
    @Published private(set) var statusText = "Open Pulse on your iPhone and choose Watch."
    /// Today's picture from the phone: score, food, goal, routine, live zone.
    @Published private(set) var companion: [String: Any] = [:]
    /// The latest cue from the phone's workout guide.
    @Published private(set) var nudge: String?
    @Published private(set) var nudgeKind: String?
    private var nudgeCounter = 0

    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var phoneReachable = false

    private static let heartRate = HKQuantityType(.heartRate)
    private static let bpmUnit = HKUnit.count().unitDivided(by: .minute())

    func activateConnectivity() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: Session control

    func start(with configuration: HKWorkoutConfiguration? = nil) {
        guard !isRunning, !isBusy else { return }
        guard HKHealthStore.isHealthDataAvailable() else {
            fail("Health data is unavailable on this watch.")
            return
        }
        isBusy = true
        statusText = "Requesting Health access…"
        let config = configuration ?? {
            let config = HKWorkoutConfiguration()
            config.activityType = .other
            config.locationType = .unknown
            return config
        }()
        store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [Self.heartRate]) { [weak self] granted, error in
            DispatchQueue.main.async {
                guard let self else { return }
                guard granted, error == nil else {
                    self.isBusy = false
                    self.fail("Allow heart rate access in Settings › Health to continue.")
                    return
                }
                self.begin(config)
            }
        }
    }

    private func begin(_ configuration: HKWorkoutConfiguration) {
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            session.delegate = self
            builder.delegate = self
            self.session = session
            self.builder = builder
            let now = Date()
            session.startActivity(with: now)
            builder.beginCollection(withStart: now) { [weak self] _, error in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isBusy = false
                    if let error {
                        self.fail(error.localizedDescription)
                        self.tearDown()
                        return
                    }
                    self.isRunning = true
                    self.statusText = "Streaming to iPhone"
                    self.send([HeartRateMessage.state: HeartRateMessage.streaming])
                }
            }
        } catch {
            isBusy = false
            fail(error.localizedDescription)
        }
    }

    func stop(reason: String? = nil) {
        guard let session, let builder else {
            isRunning = false
            return
        }
        isBusy = true
        session.end()
        builder.endCollection(withEnd: Date()) { [weak self] _, _ in
            builder.discardWorkout()
            DispatchQueue.main.async {
                guard let self else { return }
                self.tearDown()
                self.isBusy = false
                self.isRunning = false
                self.bpm = nil
                self.statusText = reason ?? "Stopped"
                var payload = [HeartRateMessage.state: HeartRateMessage.stopped]
                if let reason { payload[HeartRateMessage.reason] = reason }
                self.send(payload, guaranteed: true)
            }
        }
    }

    private func tearDown() {
        session = nil
        builder = nil
    }

    private func fail(_ text: String) {
        statusText = text
        send([HeartRateMessage.state: HeartRateMessage.stopped, HeartRateMessage.reason: text], guaranteed: true)
    }

    // MARK: Connectivity

    private func send(_ payload: [String: Any], guaranteed: Bool = false) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        } else if guaranteed {
            WCSession.default.transferUserInfo(payload)
        }
    }

    private func handle(_ message: [String: Any]) {
        guard let command = message[HeartRateMessage.command] as? String else { return }
        DispatchQueue.main.async {
            switch command {
            case HeartRateMessage.start:
                if self.isRunning {
                    self.send([HeartRateMessage.state: HeartRateMessage.streaming])
                } else {
                    self.start()
                }
            case HeartRateMessage.stop:
                self.stop(reason: "Stopped from iPhone")
            default:
                break
            }
        }
    }
}

extension WorkoutStreamer: HKWorkoutSessionDelegate {
    func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                        from fromState: HKWorkoutSessionState, date: Date) {}

    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        DispatchQueue.main.async {
            self.tearDown()
            self.isBusy = false
            self.isRunning = false
            self.bpm = nil
            self.fail("Workout session failed: " + error.localizedDescription)
        }
    }
}

extension WorkoutStreamer: HKLiveWorkoutBuilderDelegate {
    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        guard collectedTypes.contains(Self.heartRate),
              let quantity = workoutBuilder.statistics(for: Self.heartRate)?.mostRecentQuantity() else { return }
        let value = Int(quantity.doubleValue(for: Self.bpmUnit).rounded())
        DispatchQueue.main.async {
            self.bpm = value
            self.send([HeartRateMessage.bpm: value])
        }
    }
}

extension WorkoutStreamer: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext
        DispatchQueue.main.async { if !context.isEmpty { self.companion = context } }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        DispatchQueue.main.async {
            self.companion = applicationContext
            if (applicationContext["guide"] as? [String: Any]) == nil { self.nudge = nil; self.nudgeKind = nil }
        }
    }

    /// Reps and weight entered on the wrist go to the phone's guide.
    func logSet(reps: Int?, weight: Double?) {
        var payload: [String: Any] = [HeartRateMessage.command: "logSet"]
        if let reps { payload["reps"] = reps }
        if let weight { payload["weight"] = weight }
        send(payload, guaranteed: true)
        var guide = companion["guide"] as? [String: Any] ?? [:]
        guide["pendingSet"] = false
        companion["guide"] = guide
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        phoneReachable = session.isReachable
    }

    private func receiveNudge(_ message: [String: Any]) -> Bool {
        guard let kind = message["nudge"] as? String else { return false }
        DispatchQueue.main.async {
            self.nudgeCounter += 1
            self.nudge = message["text"] as? String
            self.nudgeKind = kind + "#\(self.nudgeCounter)"
        }
        return true
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if receiveNudge(message) { return }
        handle(message)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if receiveNudge(userInfo) { return }
        handle(userInfo)
    }
}

/// Keys shared with the iPhone app. Keep in sync with ios/Pulse/WatchBridge.swift.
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
