import SwiftUI

/// Provider, shortcut, body details for the burn and targets, Health writes.
struct CompanionSettingsView: View {
    @EnvironmentObject private var store: FoodStore
    @EnvironmentObject private var session: CompanionSession
    @EnvironmentObject private var health: HealthStore
    @ObservedObject private var shortcut = ShortcutProvider.shared
    @Environment(\.dismiss) private var dismiss
    @State private var kg = ""
    @State private var height = ""
    @State private var age = ""
    @State private var writeHealth = HealthWriter.enabled
    @State private var writeWorkouts = WorkoutWriter.enabled
    @State private var showLog = false
    @State private var showGoal = false
    @State private var providerChoice = UserDefaults.standard.string(forKey: "companion.provider") ?? "shortcut"
    @State private var apiKey = Keychain.read(OpenAIProvider.keyAccount) ?? ""
    @State private var model = OpenAIProvider.model
    @State private var effort = OpenAIProvider.reasoningEffort

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Provider", selection: $providerChoice) {
                        Text("ChatGPT shortcut").tag("shortcut")
                        Text("OpenAI API").tag("openai")
                    }
                    if providerChoice == "shortcut" {
                        TextField("Shortcut name", text: $shortcut.shortcutName)
                        NavigationLink("How to set up the shortcut") { ShortcutGuide() }
                    } else {
                        SecureField(Secrets.openAIKey.hasPrefix("sk-") ? "Key compiled in; paste to override" : "API key (sk-…)", text: $apiKey)
                        Picker("Model", selection: $model) {
                            Text("GPT-6.2 Sol · $2 / $10").tag("gpt-6.2-sol")
                            Text("GPT-6.1 Terra · $1 / $5").tag("gpt-6.1-terra")
                            Text("GPT-6 Luna · $0.10 / $0.50").tag("gpt-6-luna")
                            Text("GPT-5 mini").tag("gpt-5-mini")
                            Text("GPT-4.1").tag("gpt-4.1")
                            Text("GPT-4.1 mini · cheapest").tag("gpt-4.1-mini")
                        }
                        if OpenAIProvider.isReasoningModel(model) {
                            Picker("Thinking", selection: $effort) {
                                Text("Low").tag("low")
                                Text("Medium").tag("medium")
                                Text("High").tag("high")
                            }
                        }
                    }
                } header: { Text("AI provider").textCase(nil) } footer: {
                    Text(providerChoice == "shortcut"
                         ? "Runs on your ChatGPT subscription through the Pulse Ask shortcut; the phone hops to Shortcuts for each request."
                         : "Runs in the background on your own OpenAI API key (pay as you go, about a tenth of a cent per meal) and can read plate photos. The key stays in the Keychain on this phone.")
                }
                Section {
                    Button { showGoal = true } label: { LabeledContent("Goal", value: Goal.load()?.text ?? "Not set") }.foregroundStyle(.white)
                } footer: { Text("The coach, targets and plans follow the goal until you change it here.") }
                Section {
                    field("Weight", text: $kg, unit: "kg")
                    field("Height", text: $height, unit: "cm")
                    field("Age", text: $age, unit: "years")
                    Picker("Sex", selection: $store.profile.sex) {
                        Text("Unspecified").tag("unspecified"); Text("Female").tag("female"); Text("Male").tag("male")
                    }
                } header: { Text("Body").textCase(nil) } footer: {
                    Text(store.profile.bmr.map { "Resting energy about \(Int($0.rounded())) kcal a day (Mifflin–St Jeor)." } ?? "Needed for the burn estimate and the calorie target.")
                }
                Section {
                    Stepper("Activity factor \(store.profile.activityFactor, specifier: "%.1f")", value: $store.profile.activityFactor, in: 1.2...1.9, step: 0.1)
                    Stepper("Goal \(Int(store.profile.goalOffset)) kcal/day", value: $store.profile.goalOffset, in: -1000...1000, step: 100)
                    Stepper("Protein \(store.profile.proteinPerKg, specifier: "%.1f") g/kg", value: $store.profile.proteinPerKg, in: 0.8...2.4, step: 0.1)
                    TextField("Cuisine hint", text: $store.profile.cuisineHint)
                } header: { Text("Targets").textCase(nil) } footer: {
                    Text(store.profile.kcalTarget.map { "Daily target \(Int($0.rounded())) kcal" + (store.profile.proteinTarget.map { " · protein \(Int($0.rounded())) g" } ?? "") } ?? "")
                }
                Section {
                    Picker("Read Apple Health from", selection: Binding(get: { health.sourceFilter ?? "" }, set: { health.sourceFilter = $0.isEmpty ? nil : $0; Task { await health.refresh(force: true) } })) {
                        Text("All sources").tag("")
                        ForEach(health.knownSources, id: \.bundle) { Text($0.name).tag($0.bundle) }
                    }
                } header: { Text("Apple Health").textCase(nil) } footer: {
                    Text("Pulse only reads Apple Health for heart rate, HRV, sleep, steps and workouts, and never writes those. Pick Google Health here so the Fitbit's data is the only thing read, one way: Google Health → Apple Health → Pulse.")
                }
                .task { await health.loadSources() }
                Section {
                    Toggle("Write meals to Apple Health", isOn: $writeHealth)
                        .onChange(of: writeHealth) { _, on in
                            HealthWriter.enabled = on
                            if on { Task { _ = await HealthWriter.shared.authorise() } }
                        }
                    Toggle("Write Pulse sessions as workouts", isOn: $writeWorkouts)
                        .onChange(of: writeWorkouts) { _, on in
                            WorkoutWriter.enabled = on
                            if on { Task { if await WorkoutWriter.shared.authorise() { await WorkoutWriter.shared.sync(SessionSummary.load()) } } }
                        }
                } footer: { Text("Meals: dietary energy, protein, carbohydrates, fat, fibre, sugar and sodium; deleting a meal removes its entries. Sessions: a workout with the heart rate curve and energy, written once each.") }
                Section {
                    LabeledContent("Spent on the API, all time", value: String(format: "$%.3f", session.log.spentAllTime))
                    LabeledContent("Last 7 days", value: String(format: "$%.3f", session.log.spent(since: Date().addingTimeInterval(-7 * 86_400))))
                    Button("Request log") { showLog = true }
                    Button("Clear chat history", role: .destructive) { session.clearHistory() }
                } header: { Text("Usage").textCase(nil) } footer: { Text("Computed from the tokens OpenAI reports and its list prices; the shortcut route costs nothing.") }
            }
            .navigationTitle("Companion settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { save(); dismiss() } } }
            .onAppear {
                kg = store.profile.kg.map { String(format: "%g", $0) } ?? ""
                height = store.profile.heightCm.map { String(format: "%g", $0) } ?? ""
                age = store.profile.age.map(String.init) ?? ""
            }
            .sheet(isPresented: $showLog) { RequestLogView(log: session.log) }
            .sheet(isPresented: $showGoal) { GoalSetupView() }
        }
        .preferredColorScheme(.dark)
    }

    private func field(_ title: String, text: Binding<String>, unit: String) -> some View {
        HStack {
            Text(title); Spacer()
            TextField("—", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 100)
            Text(unit).foregroundStyle(.secondary)
        }
    }

    private func save() {
        Keychain.write(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), account: OpenAIProvider.keyAccount)
        OpenAIProvider.model = model
        OpenAIProvider.reasoningEffort = effort
        UserDefaults.standard.set(providerChoice, forKey: "companion.provider")
        session.use(providerChoice == "openai" ? OpenAIProvider() : ShortcutProvider.shared)
        store.profile.kg = Double(kg.replacingOccurrences(of: ",", with: "."))
        store.profile.heightCm = Double(height.replacingOccurrences(of: ",", with: "."))
        store.profile.age = Int(age)
    }
}

struct ShortcutGuide: View {
    var body: some View {
        List {
            Section {
                Text("1. Open the Shortcuts app and create a new shortcut named **Pulse Ask**.")
                Text("2. In its details, turn on *Receive input from* with **Text**.")
                Text("3. Add the action **Ask ChatGPT** and set its text to *Shortcut Input*.")
                Text("4. Add **Stop and Output** with the ChatGPT result. Tap its arrow and set *If there's nowhere to output* to **Do Nothing**.")
                Text("5. On Ask ChatGPT, tap the arrow and turn off **Show When Run**, so the result isn't shown in Shortcuts first.")
                Text("6. Come back and send a message. Pulse opens the shortcut and returns with the reply on its own.")
            } footer: {
                Text("The ChatGPT app must be installed and signed in. Each request runs on your subscription; Pulse never sees your account.")
            }
            Section {
                Link("Open Shortcuts", destination: URL(string: "shortcuts://")!)
            }
        }
        .navigationTitle("Pulse Ask shortcut")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct RequestLogView: View {
    @ObservedObject var log: PromptLog
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(log.entries) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(entry.intent).font(.subheadline.weight(.semibold))
                        Text(entry.status).font(.caption).foregroundStyle(entry.status.hasPrefix("ok") ? .green : .orange)
                        Spacer()
                        Text(String(format: "%.1f s · %d KB", entry.seconds, entry.promptBytes / 1024) + (entry.costUSD.map { $0 > 0 ? String(format: " · $%.4f", $0) : "" } ?? "")).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(entry.reply).font(.caption2.monospaced()).lineLimit(6).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Requests · 7 days")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}
