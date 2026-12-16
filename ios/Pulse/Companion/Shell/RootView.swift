import SwiftUI

/// Tabs around the untouched monitor. The monitor tab hosts the web view,
/// which stays alive across tab switches.
struct RootView: View {
    @StateObject private var store: FoodStore
    @StateObject private var session: CompanionSession
    @StateObject private var health: HealthStore
    @StateObject private var model: HealthModel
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
        _model = StateObject(wrappedValue: HealthModel(health: health, food: store))
        if arguments.contains("-companionDemo") { store.seedDemo(); health.seedDemo() }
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
            ComingSoon(title: "Train", detail: "Plans from a prompt, today's routine and set logging tied to your heart rate arrive in phase 4.")
                .tabItem { Label("Train", systemImage: "dumbbell") }
                .tag(3)
        }
        .environmentObject(store)
        .environmentObject(session)
        .environmentObject(health)
        .environmentObject(model)
        .tint(Color(hex: "#ff3547"))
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
