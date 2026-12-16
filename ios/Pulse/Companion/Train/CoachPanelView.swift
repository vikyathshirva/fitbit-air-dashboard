import SwiftUI

/// The in-session panel over the monitor: exercise, set, live heart rate,
/// rest progress, reps and weight entry, and the coach's instructions.
struct CoachPanelView: View {
    @EnvironmentObject private var guide: WorkoutGuide
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dismiss) private var dismiss
    @State private var reps = ""
    @State private var weight = ""
    @State private var detent: PresentationDetent = .fraction(0.42)

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(guide.exercise?.name ?? "Workout").font(.headline)
                    if let exercise = guide.exercise {
                        Text("Set \(min(guide.setsDone + 1, exercise.sets.count)) of \(exercise.sets.count)" + (guide.nextPrescription.map { " · \($0.label)" + ($0.load.map { " · \($0)" } ?? "") } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let bpm = guide.live.bpm {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(bpm)").font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(bpm >= Int(Double(guide.maxHR) * 0.92) ? .orange : .white)
                        Text("bpm").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            phaseRow
            if let warning = guide.warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(guide.message).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            if guide.needsDay {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(guide.planDays.enumerated()), id: \.offset) { _, item in
                            Button(item.label) { guide.useDay(item.day, week: item.week) }
                                .font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Color(hex: "#0a84ff").opacity(0.35), in: Capsule()).foregroundStyle(.white)
                        }
                        Button("Train free") { guide.trainFree() }
                            .font(.caption.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.white.opacity(0.1), in: Capsule()).foregroundStyle(.white)
                    }
                }
            }
            if guide.pendingSet != nil { entryRow }
            if guide.exercises.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(guide.exercises.enumerated()), id: \.offset) { index, exercise in
                            Button { guide.choose(index) } label: {
                                Text(exercise.name).font(.caption.weight(index == guide.exerciseIndex ? .bold : .regular))
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Color.white.opacity(index == guide.exerciseIndex ? 0.2 : 0.08), in: Capsule())
                            }
                            .foregroundStyle(.white)
                        }
                    }
                }
            }
            HStack {
                if guide.phase == .done || !guide.active {
                    Button("Review with coach") { router.coachDraft = guide.reviewDraft(); dismiss(); router.tab = 4 }
                        .buttonStyle(.borderedProminent).tint(Color(hex: "#0a84ff"))
                    Spacer()
                    Button("Close") { guide.dismissed = true; dismiss() }
                } else {
                    Button("Skip exercise") { guide.skipExercise() }.font(.footnote)
                    Spacer()
                    Button("Hide") { guide.dismissed = true; dismiss() }.font(.footnote)
                }
            }
            if detent == .large, let exercise = guide.exercise {
                Divider().overlay(Color.white.opacity(0.15))
                Text("How to do it").font(.subheadline.weight(.semibold))
                ExerciseHowToView(name: exercise.name)
            } else if guide.exercise != nil {
                Text("Pull up for photos and steps").font(.caption2).foregroundStyle(.tertiary).frame(maxWidth: .infinity)
            }
        }
        .padding(16)
        }
        .foregroundStyle(.white)
        .presentationDetents([.fraction(0.42), .large], selection: $detent)
        .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.42)))
        .presentationBackground(Color(white: 0.08))
        .onChange(of: guide.pendingSet?.id) { _, _ in
            guard let pending = guide.pendingSet else { return }
            reps = pending.reps.map(String.init) ?? ""
            weight = pending.weightKg.map { String(format: "%g", $0) } ?? ""
            if reps.isEmpty, let spec = guide.nextPrescription, let planned = spec.reps { reps = String(planned) }
        }
    }

    private var phaseRow: some View {
        HStack(spacing: 8) {
            switch guide.phase {
            case .working:
                Label("Set running", systemImage: "flame.fill").foregroundStyle(.red)
            case .resting:
                let target = guide.live.restTarget ?? 0
                let elapsed = guide.live.restElapsed ?? 0
                Label("Resting \(elapsed) s · ready at \(target) bpm", systemImage: "timer").foregroundStyle(.orange)
                if let planned = guide.nextPrescription?.rest_s {
                    ProgressView(value: min(1, Double(elapsed) / Double(max(1, planned)))).tint(.orange).frame(width: 70)
                }
            case .ready:
                Label("Ready to go", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .done:
                Label("Done", systemImage: "flag.checkered")
            case .idle:
                Label("Waiting for the first set", systemImage: "hourglass").foregroundStyle(.secondary)
            }
        }
        .font(.caption.weight(.semibold))
    }

    private var entryRow: some View {
        HStack(spacing: 8) {
            TextField("reps", text: $reps).keyboardType(.numberPad).textFieldStyle(.roundedBorder).frame(width: 70)
            TextField("kg", text: $weight).keyboardType(.decimalPad).textFieldStyle(.roundedBorder).frame(width: 80)
            Button("Log set") { guide.saveSet(reps: Int(reps), weightKg: Double(weight.replacingOccurrences(of: ",", with: "."))) }
                .buttonStyle(.borderedProminent).tint(Color(hex: "#0a84ff"))
            Spacer()
        }
    }
}
