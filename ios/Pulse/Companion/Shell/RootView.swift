import SwiftUI

/// Tabs around the untouched monitor. The monitor tab hosts the web view,
/// which stays alive across tab switches.
struct RootView: View {
    @StateObject private var store: FoodStore
    @StateObject private var session: CompanionSession
    @StateObject private var health: HealthStore
    @StateObject private var model: HealthModel
    @StateObject private var plans: PlanStore
    @State private var tab = 0
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        let store = FoodStore()
        let choice = UserDefaults.standard.string(forKey: "companion.provider") ?? (OpenAIProvider.isConfigured ? "openai" : "shortcut")
        let provider: AIProvider
        if arguments.contains("-fakeProvider") { provider = FakeProvider() }
        else if choice == "openai" { provider = OpenAIProvider() }
        else { provider = ShortcutProvider.shared }
        let health = HealthStore()
        _store = StateObject(wrappedValue: store)
        _session = StateObject(wrappedValue: CompanionSession(store: store, provider: provider))
        _health = StateObject(wrappedValue: health)
        let model = HealthModel(health: health, food: store)
        let plans = PlanStore(context: store.context)
        let session = CompanionSession(store: store, provider: provider)
        session.health = model
        session.plans = plans
        _model = StateObject(wrappedValue: model)
        _plans = StateObject(wrappedValue: plans)
        _session = StateObject(wrappedValue: session)
        if arguments.contains("-companionDemo") { store.seedDemo(); health.seedDemo(); plans.seedDemo() }
        if let index = arguments.firstIndex(of: "-tab"), index + 1 < arguments.count, let value = Int(arguments[index + 1]) { _tab = State(initialValue: value) }
    }

    var body: some View {
        TabView(selection: $tab) {
            MonitorView()
                .tabItem { Label("Monitor", systemImage: "waveform.path.ecg") }
                .tag(0)
            FoodChatView()
                .tabItem { Label("Food", systemImage: "fork.knife") }
                .tag(1)
            HealthView()
                .tabItem { Label("Health", systemImage: "heart.text.square") }
                .tag(2)
            TrainView()
                .tabItem { Label("Train", systemImage: "dumbbell") }
                .tag(3)
        }
        .environmentObject(store)
        .environmentObject(session)
        .environmentObject(health)
        .environmentObject(model)
        .environmentObject(plans)
        .tint(Color(hex: "#ff3547"))
        .onReceive(NotificationCenter.default.publisher(for: .companionSetEnded)) { note in
            let info = note.userInfo ?? [:]
            plans.detectedSetEnded(index: info["index"] as? Int ?? 0, peak: info["peak"] as? Int, duration: info["duration"] as? Int, routine: plans.routine())
        }
        .onReceive(NotificationCenter.default.publisher(for: .companionRestReady)) { note in
            if let toTarget = note.userInfo?["toTarget"] as? Int { plans.detectedRestReady(toTarget: toTarget) }
        }
        .onOpenURL { url in _ = ShortcutProvider.shared.handle(url) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await health.refresh(); await WorkoutWriter.shared.sync(SessionSummary.load()) } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .companionHistoryChanged)) { _ in
            Task { await WorkoutWriter.shared.sync(SessionSummary.load()) }
        }
    }
}

extension Notification.Name {
    static let companionHistoryChanged = Notification.Name("companion.historyChanged")
    static let companionSetEnded = Notification.Name("companion.setEnded")
    static let companionRestReady = Notification.Name("companion.restReady")
}

struct ComingSoon: View {
    let title: String
    let detail: String

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Image(systemName: "hammer").font(.largeTitle).foregroundStyle(.secondary)
                Text(detail).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }
}
