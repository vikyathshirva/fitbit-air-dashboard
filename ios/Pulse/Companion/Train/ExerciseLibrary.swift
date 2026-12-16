import Foundation

/// How to do an exercise: name, muscles, steps and two photos, from the
/// public-domain free-exercise-db bundled with the app. Photos load from
/// the project's GitHub files and are cached by the URL cache.
struct ExerciseEntry: Codable, Identifiable {
    var id: String
    var name: String
    var equipment: String?
    var muscles: [String]
    var level: String?
    var instructions: [String]
    var images: [String]

    var imageURLs: [URL] {
        images.compactMap { URL(string: "https://raw.githubusercontent.com/yuhonas/free-exercise-db/main/exercises/" + $0.replacingOccurrences(of: " ", with: "%20")) }
    }
}

enum ExerciseLibrary {
    static let entries: [ExerciseEntry] = {
        guard let url = Bundle.main.url(forResource: "exercises", withExtension: "json"), let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([ExerciseEntry].self, from: data) else { return [] }
        return list
    }()

    private static let synonyms: [String: String] = [
        "overhead": "shoulder", "ohp": "shoulder press", "military": "shoulder", "rdl": "romanian deadlift", "db": "dumbbell",
        "bb": "barbell", "kb": "kettlebell", "pullup": "pull up", "pull-up": "pull up", "chinup": "chin up", "chin-up": "chin up",
        "pushup": "push up", "push-up": "push up", "lunges": "lunge", "squats": "squat", "rows": "row", "curls": "curl",
        "raises": "raise", "presses": "press", "flyes": "fly", "flys": "fly", "extensions": "extension", "dips": "dip",
    ]
    private static let noise: Set<String> = ["the", "a", "with", "and", "on", "of", "to"]

    static func tokens(_ name: String) -> [String] {
        name.lowercased().replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "/", with: " ")
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
            .flatMap { (synonyms[$0] ?? $0).components(separatedBy: " ") }
            .map { $0.count > 3 && $0.hasSuffix("s") && !$0.hasSuffix("ss") ? String($0.dropLast()) : $0 }
            .filter { !noise.contains($0) }
    }

    /// The best match for a plan's exercise name, or nil when nothing shares enough words.
    static func match(_ name: String) -> ExerciseEntry? {
        let wanted = Set(tokens(name))
        guard !wanted.isEmpty else { return nil }
        var best: (ExerciseEntry, Double)?
        for entry in entries {
            let have = Set(tokens(entry.name))
            let overlap = Double(wanted.intersection(have).count)
            guard overlap > 0 else { continue }
            // Favour matches that cover the request and are not much longer than it.
            let score = overlap / Double(wanted.count) - 0.15 * Double(max(0, have.count - wanted.count))
            if best == nil || score > best!.1 { best = (entry, score) }
        }
        guard let best, best.1 >= 0.5 else { return nil }
        return best.0
    }
}
