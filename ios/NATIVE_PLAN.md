# Pulse native rewrite plan

Goal: replace the WKWebView dashboard with SwiftUI, keep both heart rate sources,
add an ECG animation with beeps, and ship Lock Screen, StandBy and Live Activity
widgets that show live BPM on a zone-colored background. The web app in `public/`
stays as the browser version and remains the reference for behaviour.

## Layout

```
ios/
  PulseCore/                 local Swift package shared by app, watch and widgets
    Package.swift
    Sources/PulseCore/
      Zones.swift            Zone, defaultZones, zoneFor, ZoneStore (App Group)
      SessionTotals.swift    port of createSessionTotals (add/pause/read/reset)
      Recovery.swift         port of createRecovery (points, read)
      Metrics.swift          effortPercent, loadWeight, formatDuration, calorie model
      Profile.swift          kg/resting/maximum + ProfileStore (App Group)
      SessionRecord.swift    history record + HistoryStore (App Group, max 50)
      LiveState.swift        snapshot for widgets: bpm, zone, state, updated (App Group)
    Tests/PulseCoreTests/    port of test/session.test.js, same expectations
  Pulse/
    Sources/HeartRateSource.swift   protocol (see contract)
    Sources/FitbitSource.swift      CoreBluetooth 0x180D/0x2A37, from HeartRateBridge
    Sources/WatchSource.swift       WCSession receiver, from WatchBridge
    Monitor.swift                   state machine + session logic (contract below)
    UI/...                          SwiftUI screens (Claude)
  PulseWidgets/              WidgetKit extension + Live Activity (Claude)
  PulseWatch/                unchanged streamer
```

App Group: `group.com.vikyathshirva.pulse` on Pulse, PulseWidgets (not the watch).

## Contract: Monitor (owned by Codex, consumed by Claude's UI)

```swift
@MainActor final class Monitor: ObservableObject {
  enum Phase { case idle, pairing, waiting, live, disconnected }
  enum Source: String { case fitbit, watch }

  @Published private(set) var phase: Phase
  @Published var source: Source                 // persisted; change refused while connected
  @Published private(set) var bpm: Int?         // nil unless live
  @Published private(set) var samples: [Sample] // last 60 s, oldest first; Sample {time: TimeInterval, bpm: Int, breakBefore: Bool}
  @Published private(set) var recording: Bool
  @Published private(set) var records: (high: Sample?, low: Sample?)
  @Published private(set) var recovery: Recovery?
  @Published private(set) var message: String?  // transient user-facing notice, auto-clears after 8 s
  @Published var zones: [Zone]                  // editing recalculates totals
  @Published var profile: Profile?
  let totals: SessionTotals
  let history: HistoryStore
  var watchAvailable: Bool

  func connect() async      // uses `source`; Fitbit scanning publishes `discovered: [Sensor]` + choose(_:)
  func disconnect()
  func startSession()
  func endSession()
  func startRecovery()
  func cancelRecovery()
  func metrics(at now: TimeInterval) -> SessionTotals.Reading  // times, kcal, average, tracked, load
}
```

Rules that must match `public/app.js`:
- 6 s without a reading → `.waiting` and totals paused; lost-contact flag → same.
- Readings only add to totals/records while `recording`. Samples and recovery always.
- Disconnect while recording ends and saves the session. Idle on launch, never a preview.
- Monitor writes `LiveState` to the App Group on every reading and on phase change,
  and starts/updates/ends an ActivityKit Live Activity while recording.

## Split

- Codex: PulseCore + tests, Sources, Monitor, App Group wiring in `project.yml`,
  and the `PulseWidgets` target entry in `project.yml` (Claude supplies the files).
- Claude: all SwiftUI (dashboard, digits, ring, ECG with beeps, chart, legend,
  insights, profile, zones, history), widgets and Live Activity UI.

Verification: `swift test` in PulseCore, `xcodebuild` for Pulse, PulseWatch and
PulseWidgets, install on the iPhone 13 Pro.
