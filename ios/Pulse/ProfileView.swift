import SwiftUI

/// Native editor for weight, resting and maximum heart rate.
struct ProfileView: View {
    @ObservedObject var bridge: SettingsBridge
    let draft: ProfileDraft
    @State private var weight: String
    @State private var resting: String
    @State private var maximum: String
    @State private var remember: Bool
    @State private var error: String?
    @State private var saving = false
    @FocusState private var focused: Field?

    private enum Field { case weight, resting, maximum }

    init(bridge: SettingsBridge, draft: ProfileDraft) {
        self.bridge = bridge
        self.draft = draft
        _weight = State(initialValue: draft.kg.map(Self.text) ?? "")
        _resting = State(initialValue: draft.resting.map(Self.text) ?? "")
        _maximum = State(initialValue: draft.maximum.map(Self.text) ?? "")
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
