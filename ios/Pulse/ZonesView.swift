import SwiftUI

/// Native editor for the starting BPM of each color zone.
struct ZonesView: View {
    @ObservedObject var bridge: SettingsBridge
    let draft: ZonesDraft
    @State private var starts: [String]
    @State private var error: String?
    @State private var saving = false

    init(bridge: SettingsBridge, draft: ZonesDraft) {
        self.bridge = bridge
        self.draft = draft
        _starts = State(initialValue: draft.zones.dropFirst().map { String(Int($0.start)) })
    }

    private var editable: [ZonesDraft.Zone] { Array(draft.zones.dropFirst()) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(Array(editable.enumerated()), id: \.element.id) { index, zone in
                        HStack {
                            Circle().fill(Color(hex: zone.color)).frame(width: 9, height: 9)
                            Text(zone.name)
                            Spacer()
                            TextField("", text: $starts[index])
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 90)
                            Text("bpm").foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Starting BPM").textCase(nil)
                } footer: {
                    Text(footer)
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Heart rate zones")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { bridge.zones = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(saving)
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
    }

    private var footer: String {
        guard let base = draft.zones.first else { return "" }
        return "Below \(editable.first?.name ?? "Zone 1") the ring stays red (\(base.name)). Each zone must start above the one before it. Changing the cutoffs recalculates the timers for the current session."
    }

    private func save() {
        let values = starts.map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard values.allSatisfy({ $0 != nil }) else {
            error = "Enter a whole number for each zone."
            return
        }
        saving = true
        bridge.call("saveZones", argument: values.map { $0! }) { message in
            saving = false
            if let message { error = message } else { bridge.zones = nil }
        }
    }
}

extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex.replacingOccurrences(of: "#", with: "")).scanHexInt64(&value)
        self.init(red: Double((value >> 16) & 0xff) / 255, green: Double((value >> 8) & 0xff) / 255,
                  blue: Double(value & 0xff) / 255)
    }
}
