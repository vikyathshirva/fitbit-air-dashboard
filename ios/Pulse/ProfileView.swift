import SwiftUI

/// Native editor for weight, resting and maximum heart rate.
struct ProfileView: View {
    @ObservedObject var bridge: SettingsBridge
    let draft: ProfileDraft
    @State private var weight: String
    @State private var resting: String
    @State private var maximum: String
    @State private var restTarget: String
    @State private var restMode: String
    @State private var restCap: Double
    @State private var remember: Bool
    @State private var error: String?
    @State private var saving = false
    @FocusState private var focused: Field?

    private enum Field { case weight, resting, maximum, restTarget }

    init(bridge: SettingsBridge, draft: ProfileDraft) {
        self.bridge = bridge
        self.draft = draft
        _weight = State(initialValue: draft.kg.map(Self.text) ?? "")
        _resting = State(initialValue: draft.resting.map(Self.text) ?? "")
        _maximum = State(initialValue: draft.maximum.map(Self.text) ?? "")
        _restTarget = State(initialValue: draft.restTarget.map(Self.text) ?? "")
        _restMode = State(initialValue: draft.restMode ?? "adaptive")
        _restCap = State(initialValue: draft.restCap ?? 150)
        _remember = State(initialValue: draft.remember)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field("Weight", unit: "kg", text: $weight, field: .weight, decimal: true)
                    field("Resting heart rate", unit: "bpm", text: $resting, field: .resting)
                } header: {
                    Text("Calories").textCase(nil)
                } footer: {
                    Text(draft.requireCalories
                         ? "Both values are needed to estimate calories during a session."
                         : "Weight and resting BPM estimate calories, including resting energy.")
                }
                Section {
                    field("Maximum heart rate", unit: "bpm", text: $maximum, field: .maximum)
                } header: {
                    Text("Insights").textCase(nil)
                } footer: {
                    Text("A known maximum enables training load. Live effort also needs your resting BPM. Pulse never infers your maximum from a session.")
                }
                Section {
                    Picker("Rest timer", selection: $restMode) {
                        Text("Adaptive").tag("adaptive")
                        Text("Fixed target").tag("fixed")
                    }
                    if restMode == "adaptive" {
                        Stepper("Longest rest \(Int(restCap)) s", value: $restCap, in: 30...600, step: 15)
                    } else {
                        field("Rest target between sets", unit: "bpm", text: $restTarget, field: .restTarget)
                    }
                } header: {
                    Text("Strength").textCase(nil)
                } footer: {
                    Text(restMode == "adaptive"
                         ? "Ready once you've recovered 70% of the set's rise above the heart rate you started it from, which drifts up through a session. Never before 60 s, never later than the longest rest. About 90 s suits isolation work, 150 to 180 s heavy compounds."
                         : "Ready once your heart rate falls to this value." + (draft.restDefault.map { " Leave blank to use \(Int($0)) bpm, about 35% of your heart rate reserve." } ?? ""))
                }
                Section {
                    Toggle("Remember my details on this iPhone", isOn: $remember)
                } footer: {
                    if draft.demoHint {
                        Text("Preview uses 70 kg, 65 resting BPM and 190 maximum BPM as examples.")
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
                if draft.hasProfile {
                    Section {
                        Button("Remove my details", role: .destructive) {
                            bridge.call("clearProfile") { _ in bridge.profile = nil }
                        }
                    }
                }
            }
            .navigationTitle("Heart rate profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { bridge.profile = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(saving)
                }
            }
            .onAppear { focused = draft.requireCalories ? .weight : .maximum }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
    }

    private func field(_ title: String, unit: String, text: Binding<String>, field: Field, decimal: Bool = false) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("—", text: text)
                .keyboardType(decimal ? .decimalPad : .numberPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 110)
                .focused($focused, equals: field)
            Text(unit).foregroundStyle(.secondary)
        }
    }

    private func save() {
        saving = true
        var inputs: [String: Any] = ["remember": remember]
        inputs["kg"] = Self.number(weight) ?? NSNull()
        inputs["resting"] = Self.number(resting) ?? NSNull()
        inputs["maximum"] = Self.number(maximum) ?? NSNull()
        inputs["restTarget"] = Self.number(restTarget) ?? NSNull()
        inputs["restMode"] = restMode
        inputs["restCap"] = Int(restCap)
        bridge.call("saveProfile", argument: inputs) { message in
            saving = false
            if let message { error = message } else { bridge.profile = nil }
        }
    }

    private static func text(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }

    private static func number(_ text: String) -> Double? {
        let cleaned = text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let value = Double(cleaned), value > 0 else { return nil }
        return value
    }
}
