import SwiftUI

/// Photos and steps for an exercise, or a coach-written description when
/// the library has no match.
struct ExerciseHowToView: View {
    let name: String
    @EnvironmentObject private var coach: CoachSession
    @State private var described: [String]?
    @State private var asking = false
    @State private var error: String?

    private var entry: ExerciseEntry? { ExerciseLibrary.match(name) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let entry {
                HStack(spacing: 8) {
                    ForEach(entry.imageURLs.prefix(2), id: \.self) { url in
                        // The photo fills a fixed box and is clipped to it, so wide images never spill out.
                        Color.white.opacity(0.06)
                            .frame(height: 150)
                            .overlay {
                                AsyncImage(url: url) { phase in
                                    switch phase {
                                    case .success(let image): image.resizable().scaledToFill()
                                    case .failure: Image(systemName: "photo").foregroundStyle(.secondary)
                                    default: ProgressView()
                                    }
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .contentShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
                HStack(spacing: 6) {
                    Text(entry.name).font(.subheadline.weight(.semibold))
                    if entry.name.caseInsensitiveCompare(name) != .orderedSame { Text("closest match").font(.caption2).foregroundStyle(.secondary) }
                    Spacer()
                    Text(([entry.equipment].compactMap { $0 } + Array(entry.muscles.prefix(2))).joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
                }
                ForEach(Array(entry.instructions.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(index + 1)").font(.caption.weight(.bold)).foregroundStyle(Color(hex: "#0a84ff")).frame(width: 16, alignment: .trailing)
                        Text(step).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("Photos and steps: free-exercise-db, public domain.").font(.caption2).foregroundStyle(.tertiary)
            } else if let described {
                ForEach(Array(described.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(index + 1)").font(.caption.weight(.bold)).foregroundStyle(Color(hex: "#0a84ff")).frame(width: 16, alignment: .trailing)
                        Text(step).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("Written by the coach.").font(.caption2).foregroundStyle(.tertiary)
            } else {
                Text("No photos in the library for \"\(name)\".").font(.caption).foregroundStyle(.secondary)
                Button { Task { await describe() } } label: {
                    HStack(spacing: 6) { if asking { ProgressView().controlSize(.mini) }; Text(asking ? "Asking the coach…" : "Ask the coach how to do it") }
                }
                .font(.caption.weight(.semibold)).disabled(asking)
                if let error { Text(error).font(.caption2).foregroundStyle(.orange) }
            }
        }
        .onAppear {
            if let data = UserDefaults.standard.data(forKey: "companion.howto." + name.lowercased()), let saved = try? JSONDecoder().decode([String].self, from: data) {
                described = saved
            }
        }
    }

    private func describe() async {
        asking = true
        defer { asking = false }
        do {
            let (answer, _) = try await coach.session.describeExercise(name)
            let steps = answer.points ?? []
            described = steps.isEmpty ? [answer.headline ?? "No description."] : steps
            if let data = try? JSONEncoder().encode(described) { UserDefaults.standard.set(data, forKey: "companion.howto." + name.lowercased()) }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
