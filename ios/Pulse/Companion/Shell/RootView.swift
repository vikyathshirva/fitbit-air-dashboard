import SwiftUI
import WidgetKit

/// Tabs around the untouched monitor. The monitor tab hosts the web view,
/// which stays alive across tab switches.
/// Tab selection and hand-offs between tabs.
final class AppRouter: ObservableObject {
    @Published var tab = 0
    @Published var coachDraft: String?
    @Published var goalDraft: String?
}

/// The coach conversation, kept apart from the food chat.
final class CoachSession: ObservableObject {
    let session: CompanionSession
    init(_ session: CompanionSession) { self.session = session }
}

struct RootView: View {
    @StateObject private var store: FoodStore
    @StateObject private var session: CompanionSession
    @StateObject private var coach: CoachSession
    @StateObject private var router = AppRouter()
    @StateObject private var health: HealthStore
    @StateObject private var model: HealthModel
    @StateObject private var plans: PlanStore
    @StateObject private var guide: WorkoutGuide
    @State private var showGoal = false
    @State private var planText: String?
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
        let session = CompanionSession(store: store, provider: provider, scope: .food)
        session.health = model
        session.plans = plans
        let coachSession = CompanionSession(store: store, provider: provider, scope: .coach)
        coachSession.health = model
        coachSession.plans = plans
        model.session = coachSession
        _coach = StateObject(wrappedValue: CoachSession(coachSession))
        _guide = StateObject(wrappedValue: WorkoutGuide(plans: plans, profile: { store.profile }))
        _model = StateObject(wrappedValue: model)
        _plans = StateObject(wrappedValue: plans)
        _session = StateObject(wrappedValue: session)
        if arguments.contains("-companionDemo") { store.seedDemo(); health.seedDemo(); plans.seedDemo() }
        if let index = arguments.firstIndex(of: "-tab"), index + 1 < arguments.count, let value = Int(arguments[index + 1]) { _router = StateObject(wrappedValue: { let r = AppRouter(); r.tab = value; return r }()) }
    }

    var body: some View {
        TabView(selection: $router.tab) {
            MonitorView()
                .sheet(isPresented: Binding(get: { guide.active && !guide.dismissed && router.tab == 0 }, set: { if !$0 { guide.dismissed = true } })) {
                    CoachPanelView().environmentObject(guide).environmentObject(router).environmentObject(coach)
                }
                .overlay(alignment: .bottomTrailing) {
                    if guide.active && guide.dismissed {
                        Button { guide.dismissed = false } label: {
                            Label(guide.exercise?.name ?? "Coach", systemImage: "figure.strengthtraining.traditional")
                                .font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 8)
                                .background(Color(hex: "#0a84ff"), in: Capsule()).foregroundStyle(.white)
                        }
                        .padding(16)
                    }
                }
                .tabItem { Label("Monitor", systemImage: "waveform.path.ecg") }
                .tag(0)
            FoodTabView()
                .tabItem { Label("Food", systemImage: "fork.knife") }
                .tag(1)
            HealthView()
                .tabItem { Label("Health", systemImage: "heart.text.square") }
                .tag(2)
            TrainView()
                .tabItem { Label("Train", systemImage: "dumbbell") }
                .tag(3)
            CoachView()
                .tabItem { Label("Coach", systemImage: "bubble.left.and.text.bubble.right") }
                .tag(4)
        }
        .environmentObject(router)
        .environmentObject(coach)
        .environmentObject(guide)
        .environmentObject(store)
        .environmentObject(session)
        .environmentObject(health)
        .environmentObject(model)
        .environmentObject(plans)
        .tint(Color(hex: "#ff3547"))
        .onReceive(NotificationCenter.default.publisher(for: .companionSetEnded)) { note in
            let info = note.userInfo ?? [:]
            plans.detectedSetEnded(index: info["index"] as? Int ?? 0, peak: info["peak"] as? Int, duration: info["duration"] as? Int, routine: plans.routine())
            if guide.active { plans.pendingSet = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: .companionWatchLogSet)) { note in
            let info = note.userInfo ?? [:]
            if guide.pendingSet != nil {
                guide.saveSet(reps: info["reps"] as? Int, weightKg: info["weight"] as? Double)
            } else if let pending = plans.pendingSet {
                pending.reps = info["reps"] as? Int
                pending.weightKg = info["weight"] as? Double
                plans.update(pending)
                plans.pendingSet = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .companionRestReady)) { note in
            if let toTarget = note.userInfo?["toTarget"] as? Int { plans.detectedRestReady(toTarget: toTarget) }
        }
        .onOpenURL { url in _ = ShortcutProvider.shared.handle(url) }
        .onAppear {
            if Goal.load() == nil, !UserDefaults.standard.bool(forKey: "companion.goalPrompted"), !ProcessInfo.processInfo.arguments.contains("-companionDemo") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { planText = "onboarding" }
            }
        }
        .sheet(isPresented: $showGoal) { GoalSetupView(onPlan: { planText = $0; router.tab = 3 }).environmentObject(store).environmentObject(model) }
        .sheet(item: Binding(get: { router.goalDraft.map { PlanSeed(text: $0) } }, set: { router.goalDraft = $0?.text })) { seed in
            GoalSetupView(initialText: seed.text).environmentObject(store).environmentObject(model)
        }
        .sheet(item: Binding(get: { planText.map { PlanSeed(text: $0) } }, set: { planText = $0?.text })) { _ in
            PlanChatView(mode: .create).environmentObject(plans).environmentObject(coach.session).environmentObject(router).environmentObject(store).environmentObject(model)
                .interactiveDismissDisabled(Goal.load() == nil)
                .onDisappear { UserDefaults.standard.set(true, forKey: "companion.goalPrompted") }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await health.refresh(); await WorkoutWriter.shared.sync(SessionSummary.load()); await model.refreshBriefing(reason: Calendar.current.component(.hour, from: .now) < 12 ? "morning" : "update"); publishWidgets() } }
            if phase == .background { publishWidgets() }
        }
        .onChange(of: store.version) { _, _ in publishWidgets() }
        .onChange(of: health.cache.fetchedAt) { _, _ in publishWidgets() }
        .onReceive(NotificationCenter.default.publisher(for: .companionHistoryChanged)) { _ in
            Task { await WorkoutWriter.shared.sync(SessionSummary.load()) }
        }
    }
}

struct PlanSeed: Identifiable { var text: String; var id: String { text } }

/// Merges the companion picture with the live session state and pushes it to the watch.
final class WatchContext {
    static let shared = WatchContext()
    var push: (([String: Any]) -> Void)?
    private var companion: [String: Any] = [:]
    private var live: [String: Any] = [:]
    private var lastPush = Date.distantPast

    func update(score: Int?, band: String, reason: String, intake: Double, remaining: Double?, protein: Double, proteinTarget: Double?, goal: String?, goalDays: Int?, routine: String?) {
        var next: [String: Any] = ["band": band, "reason": reason, "intake": intake, "protein": protein]
        if let score { next["gtg"] = score }
        if let remaining { next["remaining"] = remaining }
        if let proteinTarget { next["proteinTarget"] = proteinTarget }
        if let goal { next["goal"] = goal }
        if let goalDays { next["goalDays"] = goalDays }
        if let routine { next["routine"] = routine }
        companion = next
        send(force: true)
    }

    var nudge: (([String: Any]) -> Void)?
    private var guide: [String: Any] = [:]

    func updateLive(zoneName: String, zoneColor: String, recording: Bool, tracked: Double, kcal: Double?) {
        live = ["zoneName": zoneName, "zoneColor": zoneColor, "recording": recording, "tracked": tracked]
        if let kcal { live["kcal"] = kcal }
        send(force: false)
    }

    /// The workout guide's state for the watch's Workout page.
    func updateGuide(_ state: [String: Any]?) {
        guide = state ?? [:]
        send(force: true)
    }

    private var lastGuidePush = Date.distantPast
    func updateGuideThrottled(_ state: [String: Any]?) {
        guard Date().timeIntervalSince(lastGuidePush) >= 5 else { return }
        lastGuidePush = Date()
        updateGuide(state)
    }

    /// An immediate cue: ready, set ended, warning. The watch plays a haptic.
    func sendNudge(kind: String, text: String) {
        nudge?(["nudge": kind, "text": text])
    }

    private func send(force: Bool) {
        guard force || Date().timeIntervalSince(lastPush) >= 5 else { return }
        lastPush = Date()
        var merged = companion.merging(live) { $1 }
        if !guide.isEmpty { merged["guide"] = guide }
        push?(merged)
    }
}

extension RootView {
    /// The GTG and Food widgets read this from the App Group.
    func publishWidgets() {
        let gtg = model.gtg
        let balance = store.balance()
        CompanionWidgetState(gtgScore: gtg.confidence == .low && gtg.hrv == nil && gtg.sleep == nil && gtg.load == nil ? nil : Int(gtg.score),
                             band: gtg.band.rawValue, reason: gtg.reason, confidence: gtg.confidence.rawValue + " confidence",
                             intakeKcal: balance.intake, targetKcal: balance.target, remainingKcal: balance.remaining,
                             proteinG: balance.protein, proteinTargetG: balance.proteinTarget, burnedKcal: balance.burned,
                             goalText: Goal.load()?.text, goalDaysLeft: Goal.load()?.daysLeft, updated: .now).save()
        WidgetCenter.shared.reloadTimelines(ofKind: "PulseGTGWidget")
        WidgetCenter.shared.reloadTimelines(ofKind: "PulseFoodWidget")
        WatchContext.shared.update(score: gtg.confidence == .low && gtg.hrv == nil && gtg.sleep == nil && gtg.load == nil ? nil : Int(gtg.score),
                                   band: gtg.band.rawValue, reason: gtg.reason, intake: balance.intake, remaining: balance.remaining,
                                   protein: balance.protein, proteinTarget: balance.proteinTarget, goal: Goal.load()?.text, goalDays: Goal.load()?.daysLeft,
                                   routine: plans.routine().map { $0.day.focus + ": " + $0.exercises.map(\.name).prefix(3).joined(separator: ", ") })
    }
}

extension Notification.Name {
    static let companionHistoryChanged = Notification.Name("companion.historyChanged")
    static let companionSetEnded = Notification.Name("companion.setEnded")
    static let companionRestReady = Notification.Name("companion.restReady")
    static let companionLive = Notification.Name("companion.live")
    static let companionWatchLogSet = Notification.Name("companion.watchLogSet")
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
