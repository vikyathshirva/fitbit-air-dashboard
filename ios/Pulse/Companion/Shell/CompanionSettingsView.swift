import SwiftUI

/// Provider, shortcut, body details for the burn and targets, Health writes.
struct CompanionSettingsView: View {
    @EnvironmentObject private var store: FoodStore
    @EnvironmentObject private var session: CompanionSession
    @ObservedObject private var shortcut = ShortcutProvider.shared
    @Environment(\.dismiss) private var dismiss
    @State private var kg = ""
    @State private var height = ""
    @State private var age = ""
    @State private var writeHealth = HealthWriter.enabled
    @State private var showLog = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Provider", value: session.provider.name)
                    TextField("Shortcut name", text: $shortcut.shortcutName)
                    NavigationLink("How to set up the shortcut") { ShortcutGuide() }
                } header: { Text("ChatGPT").textCase(nil) } footer: {
                    Text("Requests run through the Pulse Ask shortcut on your own ChatGPT subscription. The OpenAI API key provider comes in a later phase.")
                }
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
                    Toggle("Write meals to Apple Health", isOn: $writeHealth)
                        .onChange(of: writeHealth) { _, on in
                            HealthWriter.enabled = on
                            if on { Task { _ = await HealthWriter.shared.authorise() } }
                        }
                } footer: { Text("Dietary energy, protein, carbohydrates, fat, fibre, sugar and sodium. Deleting a meal removes its entries.") }
                Section {
                    Button("Request log") { showLog = true }
                }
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
                Text("4. Add **Stop and Output** with the ChatGPT result.")
                Text("5. Come back and send a message. Pulse opens the shortcut and reads its reply.")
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
                        Text(String(format: "%.1f s · %d KB", entry.seconds, entry.promptBytes / 1024)).font(.caption).foregroundStyle(.secondary)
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
