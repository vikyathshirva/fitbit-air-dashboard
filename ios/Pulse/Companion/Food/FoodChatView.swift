import PhotosUI
import SwiftUI
import UIKit

/// The food chat: type what you ate, attach a photo, a camera shot or a PDF,
/// get item cards back, fix portions, log. Replies come only as cards.
struct FoodChatView: View {
    var asSheet = false
    var overview: AnyView? = nil
    /// Start with a clean screen each time; earlier days stay a tap away.
    var freshStart = false
    @State private var cutoff: Date?
    @EnvironmentObject private var store: FoodStore
    @EnvironmentObject private var session: CompanionSession
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var attachments: [Attachment] = []
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var showDay = false
    @State private var showSettings = false
    @State private var jumpTo: UUID?
    @FocusState private var focused: Bool
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if let overview { overview.padding(.bottom, 6) }
                            if cutoff != nil, session.entries.contains(where: { $0.at < cutoff! }) {
                                Button { cutoff = nil } label: {
                                    Label("Show earlier conversation", systemImage: "chevron.up").font(.caption.weight(.semibold))
                                }
                                .frame(maxWidth: .infinity)
                            }
                            if visibleEntries.isEmpty { intro }
                            ForEach(visibleEntries) { entry in
                                if session.startsDay(entry) || entry.id == visibleEntries.first?.id {
                                    Text(dayLabel(entry.at)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity).padding(.top, 8)
                                }
                                ChatEntryView(entry: entry).id(entry.id)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 16)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onTapGesture { focused = false }
                    .onChange(of: session.entries.count) { _, _ in
                        if let last = session.entries.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                    }
                    .onAppear {
                        if let last = visibleEntries.last { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { proxy.scrollTo(last.id, anchor: .bottom) } }
                    }
                    .onChange(of: jumpTo) { _, id in
                        guard let id else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { withAnimation { proxy.scrollTo(id, anchor: .top) }; jumpTo = nil }
                    }
                }
                composer
            }
            .background(Color.black)
            .navigationTitle(session.scope == .coach ? "Coach" : "Log food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if asSheet { Button("Done") { dismiss() } } else { Button { showSettings = true } label: { Image(systemName: "gearshape") } }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 14) {
                        if !session.days.isEmpty {
                            Menu {
                                ForEach(session.days, id: \.first) { day in
                                    Button { cutoff = nil; jumpTo = day.first } label: {
                                        Text(dayLabel(day.date) + " · \(day.count)")
                                    }
                                }
                            } label: { Image(systemName: "calendar") }
                        }
                        if session.scope == .food {
                            Button { showDay = true } label: { Label(dayLabel, systemImage: "chart.pie") }
                        }
                    }
                }
            }
            .onAppear {
                if freshStart { cutoff = Date() }
                if session.scope == .coach, let draft = router.coachDraft { text = draft; router.coachDraft = nil; focused = true }
                #if targetEnvironment(simulator)
                let arguments = ProcessInfo.processInfo.arguments
                if arguments.contains("-demoChat"), session.entries.isEmpty {
                    Task { await session.send("chicken shawarma wrap and a mango lassi", attachments: []) }
                }
                if arguments.contains("-showDay") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { showDay = true } }
                #endif
            }
            .sheet(isPresented: $showDay) { DayView(onLog: { kind in session.pendingKind = kind; focused = true }).environmentObject(session) }
            .sheet(isPresented: $showSettings) { CompanionSettingsView() }
            .sheet(isPresented: $showCamera) { CameraPicker { image in attachments.append(.image(image, name: "Camera")) } }
            .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.pdf, .plainText, .utf8PlainText, .text, .json, .commaSeparatedText, .rtf, .image, .heic, .jpeg, .png], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                for url in urls {
                    let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    try? FileManager.default.removeItem(at: copy)
                    guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { continue }
                    let ext = copy.pathExtension.lowercased()
                    if ext == "pdf" {
                        attachments.append(.pdf(copy, name: url.lastPathComponent))
                    } else if ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp"].contains(ext), let data = try? Data(contentsOf: copy), let image = UIImage(data: data) {
                        attachments.append(.image(image, name: url.lastPathComponent))
                    } else {
                        attachments.append(.textFile(copy, name: url.lastPathComponent))
                    }
                }
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        attachments.append(.image(image, name: "Photo"))
                    }
                    photoItem = nil
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var visibleEntries: [ChatEntry] {
        guard let cutoff else { return session.entries }
        return session.entries.filter { $0.at >= cutoff }
    }

    private func dayLabel(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    private var dayLabel: String {
        let balance = store.balance()
        if let remaining = balance.remaining { return "\(Int(remaining.rounded())) left" }
        return "\(Int(balance.intake.rounded())) kcal"
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(session.scope == .coach ? "Talk to your coach" : "What did you eat?").font(.title3.weight(.semibold))
            Text(session.scope == .coach
                 ? "Training, the plan, readiness, sleep, weight, how the week is going. The coach sees your goal, today's briefing and your numbers. Food logging lives in the Food tab."
                 : "Type it, or add a photo of a label or menu, or a file: PDF, text, Markdown, CSV. It's logged straight away; tap an item to fix a portion, Undo to take it back. Food questions are fine too: \"what should I have for dinner to hit my protein?\" Replies are estimates.")
                .font(.footnote).foregroundStyle(.secondary)
            Text(session.provider is ShortcutProvider
                 ? "Uses your ChatGPT subscription through the Pulse Ask shortcut. Set it up once in Settings."
                 : session.scope == .coach ? "Uses the OpenAI API with your key, in the background." : "Uses the OpenAI API with your key, in the background. Photos of food are understood directly.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.top, 8)
    }

    private var composer: some View {
        VStack(spacing: 8) {
            if let kind = session.pendingKind {
                HStack {
                    Label("Logging \(kind)", systemImage: "fork.knife").font(.footnote.weight(.semibold))
                    Spacer()
                    Button { session.pendingKind = nil } label: { Image(systemName: "xmark.circle.fill") }.foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
            }
            if !attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(attachments) { attachment in
                            ZStack(alignment: .topTrailing) {
                                Group {
                                    if let thumb = attachment.thumbnail {
                                        Image(uiImage: thumb).resizable().scaledToFill()
                                    } else {
                                        Image(systemName: "doc.text")
                                    }
                                }
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                Button { attachments.removeAll { $0.id == attachment.id } } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.white, .black.opacity(0.7))
                                }
                                .offset(x: 6, y: -6)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    Button { showPhotos = true } label: { Label("Photo library", systemImage: "photo") }
                    Button { showCamera = true } label: { Label("Camera", systemImage: "camera") }
                    Button { showFiles = true } label: { Label("Files", systemImage: "doc") }
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.12), in: Circle())
                        .foregroundStyle(Color(white: 0.85))
                }
                HStack(alignment: .bottom, spacing: 6) {
                    TextField(session.scope == .coach ? "Ask your coach…" : "What did you eat?", text: $text, axis: .vertical)
                        .lineLimit(1...5)
                        .focused($focused)
                        .padding(.leading, 12).padding(.vertical, 7)
                    Button(action: send) {
                        Image(systemName: "arrow.up")
                            .font(.body.weight(.bold))
                            .frame(width: 28, height: 28)
                            .background(canSend ? Color(hex: "#0a84ff") : Color.white.opacity(0.18), in: Circle())
                            .foregroundStyle(.white)
                    }
                    .disabled(!canSend)
                    .padding(3)
                }
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.14), lineWidth: 1))
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .padding(.top, 8)
        .background(Color.black)
    }

    private var canSend: Bool { !session.busy && (!text.trimmingCharacters(in: .whitespaces).isEmpty || !attachments.isEmpty) }

    private func send() {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = attachments
        text = ""
        attachments = []
        focused = false
        Task { await session.send(message, attachments: files) }
    }
}

/// One line of the chat: what the user sent, or a typed card back. Kept on
/// disk so the conversation reads back by day.
struct ChatEntry: Identifiable, Codable {
    enum Content: Codable {
        case user(text: String, attachments: [String])
        case working(String)
        case food(FoodLogResponse, logged: Bool)
        case answer(AnswerResponse)
        case plan(PlanResponse, adopted: Bool)
        case referral
        case failure(String)
    }
    struct Usage: Codable { var inputTokens: Int; var outputTokens: Int; var costUSD: Double; var seconds: Double }

    var id = UUID()
    var at = Date()
    var content: Content
    var rid: String?
    var usage: Usage?
    var planApplied: Bool?
    var settingsApplied: Bool?
}

struct ChatEntryView: View {
    let entry: ChatEntry
    @EnvironmentObject private var session: CompanionSession

    var body: some View {
        switch entry.content {
        case .user(let text, let attachments):
            HStack {
                Spacer(minLength: 60)
                VStack(alignment: .trailing, spacing: 4) {
                    if !text.isEmpty { Text(text).font(.body) }
                    ForEach(attachments, id: \.self) { Label($0, systemImage: "paperclip").font(.caption).opacity(0.85) }
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(Color(hex: "#0a84ff"), in: Bubble(tail: .right))
                .foregroundStyle(.white)
            }
        case .working(let status):
            HStack {
                HStack(spacing: 8) { ProgressView().tint(.secondary); Text(status).font(.subheadline).foregroundStyle(.secondary) }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Color(white: 0.16), in: Bubble(tail: .left))
                Spacer(minLength: 60)
            }
        case .food(let response, let logged):
            FoodCard(entry: entry, response: response, logged: logged)
        case .answer(let answer):
            card {
                if let headline = answer.headline { Text(headline).font(.headline) }
                ForEach(answer.points ?? [], id: \.self) { Label($0, systemImage: "circle.fill").labelStyle(.titleOnly).font(.subheadline) }
                if let edits = answer.plan_edits, !edits.isEmpty { PlanEditsBlock(entry: entry, answer: answer) }
                if let proposal = answer.settings, !proposal.isEmpty { SettingsBlock(entry: entry, proposal: proposal) }
                if let sources = answer.sources, !sources.isEmpty { Text(sources.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                if let confidence = answer.confidence { Text("Confidence " + confidence.rawValue).font(.caption).foregroundStyle(.secondary) }
                if let usage = entry.usage { Text(ChatEntryView.caption(usage)).font(.caption2).foregroundStyle(.secondary) }
            }
        case .plan(let plan, let adopted):
            card { PlanCard(entry: entry, plan: plan, adopted: adopted) }
        case .referral:
            card {
                Label("That's one for a clinician", systemImage: "stethoscope").font(.headline)
                Text("Pulse doesn't give medical advice. For symptoms, conditions or medication, speak to a doctor or pharmacist.").font(.subheadline)
            }
        case .failure(let message):
            card {
                Label("Couldn't read that", systemImage: "exclamationmark.triangle").font(.headline).foregroundStyle(.orange)
                Text(message).font(.subheadline).foregroundStyle(.secondary)
                Button { Task { await session.retry(entry: entry) } } label: { Label("Retry", systemImage: "arrow.clockwise") }
                    .font(.subheadline.weight(.semibold)).disabled(session.busy)
            }
        }
    }

    static func caption(_ usage: ChatEntry.Usage) -> String {
        let tokens = usage.inputTokens + usage.outputTokens
        guard tokens > 0 else { return String(format: "%.1f s", usage.seconds) }
        return "\(tokens) tokens · " + (usage.costUSD >= 0.001 ? String(format: "$%.3f", usage.costUSD) : String(format: "%.2f¢", usage.costUSD * 100)) + String(format: " · %.1f s", usage.seconds)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 8) { content() }
                .padding(14)
                .background(Color(white: 0.16), in: Bubble(tail: .left))
            Spacer(minLength: 40)
        }
    }
}

/// Items with portions and macros, editable before logging.
struct FoodCard: View {
    let entry: ChatEntry
    @State var response: FoodLogResponse
    var logged: Bool
    @EnvironmentObject private var session: CompanionSession
    @State private var editing: FoodLogResponse.Item?

    init(entry: ChatEntry, response: FoodLogResponse, logged: Bool) {
        self.entry = entry
        _response = State(initialValue: response)
        self.logged = logged
    }

    private var total: Double { response.items.reduce(0) { $0 + $1.kcal } }
    private var usageCaption: String? { entry.usage.map { ChatEntryView.caption($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(response.mealKind?.capitalized ?? "Meal").font(.headline)
                Spacer()
                Text("\(Int(total.rounded())) kcal").font(.headline.monospacedDigit())
            }
            ForEach(Array(response.items.enumerated()), id: \.offset) { index, item in
                Button { editing = item } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.name).font(.subheadline.weight(.semibold))
                                if item.needsCheck { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange).font(.caption) }
                                if item.confidence == .low { Text("low").font(.caption2).foregroundStyle(.secondary) }
                            }
                            Text(item.portion + " · P \(Int(item.protein_g)) · C \(Int(item.carbs_g)) · F \(Int(item.fat_g))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(Int(item.kcal.rounded()))").font(.subheadline.monospacedDigit())
                    }
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Remove item", role: .destructive) {
                        response.items.remove(at: index)
                        if logged { session.updateLogged(entry: entry, response: response) }
                    }
                }
            }
            if let unresolved = response.unresolved, !unresolved.isEmpty {
                Text("Not recognised: " + unresolved.joined(separator: ", ")).font(.caption).foregroundStyle(.orange)
            }
            if let question = response.question, !question.isEmpty {
                Text(question).font(.footnote).foregroundStyle(.secondary)
            }
            if let reply = response.reply, !reply.isEmpty { Text(reply).font(.subheadline).padding(.top, 2) }
            HStack {
                Text(usageCaption ?? "Estimates · tap an item to edit").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                if logged {
                    Label("Logged", systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(.green)
                    Button("Undo") { session.unlog(entry: entry, response: response) }.font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Log") { session.log(entry: entry, response: response) }
                        .buttonStyle(.borderedProminent).tint(Color(hex: "#0a84ff"))
                        .disabled(response.items.isEmpty)
                }
            }
        }
        .padding(14)
        .background(Color(white: 0.16), in: Bubble(tail: .left))
        .padding(.trailing, 24)
        .sheet(item: $editing) { item in
            FoodItemEditor(item: item) { updated in
                if let index = response.items.firstIndex(where: { $0.id == item.id }) { response.items[index] = updated }
                if logged { session.updateLogged(entry: entry, response: response) }
            }
        }
    }
}

/// A plan the coach transcribed from your message or file, ready to adopt.
struct PlanCard: View {
    let entry: ChatEntry
    let plan: PlanResponse
    let adopted: Bool
    @EnvironmentObject private var session: CompanionSession
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(plan.name, systemImage: "list.bullet.clipboard").font(.headline)
            if !plan.goal.isEmpty { Text(plan.goal).font(.caption).foregroundStyle(.secondary) }
            if let rationale = plan.rationale { Text(rationale).font(.caption).foregroundStyle(.secondary) }
            ForEach(Array((plan.weeks.first?.days ?? []).enumerated()), id: \.offset) { _, day in
                VStack(alignment: .leading, spacing: 2) {
                    Text(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"][max(0, min(6, day.weekday - 1))] + " · " + day.focus).font(.subheadline.weight(.semibold))
                    Text(day.exercises.map { "\($0.name) \($0.sets.count)×\($0.sets.first?.label ?? "—")" }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
            }
            if plan.weeks.count > 1 { Text("\(plan.weeks.count) weeks").font(.caption2).foregroundStyle(.secondary) }
            if let usage = entry.usage { Text(ChatEntryView.caption(usage)).font(.caption2).foregroundStyle(.secondary) }
            HStack {
                if adopted {
                    Label("In use", systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(.green)
                } else {
                    Button("Use this plan") { session.adoptPlan(entry: entry, plan: plan) }
                        .buttonStyle(.borderedProminent).tint(Color(hex: "#0a84ff")).font(.subheadline)
                }
                Spacer()
                Button("Update goal") { router.goalDraft = plan.goal.isEmpty ? plan.name : plan.goal }.font(.caption)
            }
        }
    }
}

/// Goal and target changes a coach reply proposed, with Apply.
struct SettingsBlock: View {
    let entry: ChatEntry
    let proposal: SettingsProposal
    @EnvironmentObject private var session: CompanionSession

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().overlay(Color.white.opacity(0.15))
            Label(proposal.reason ?? "Suggested settings", systemImage: "slider.horizontal.3").font(.subheadline.weight(.semibold))
            ForEach(proposal.lines, id: \.self) { Label($0, systemImage: "arrow.right").font(.caption).foregroundStyle(.secondary) }
            if entry.settingsApplied == true {
                Label("Applied", systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(.green)
            } else {
                Button("Apply settings") { session.applySettings(entry: entry) }
                    .buttonStyle(.borderedProminent).tint(Color(hex: "#0a84ff")).font(.subheadline)
            }
        }
    }
}

/// Plan changes a coach reply proposed, previewed against the active plan, with Apply.
struct PlanEditsBlock: View {
    let entry: ChatEntry
    let answer: AnswerResponse
    @EnvironmentObject private var session: CompanionSession
    @State private var error: String?

    var body: some View {
        let preview = session.plans?.activePlan?.plan.map { PlanEditor.apply(answer.plan_edits ?? [], to: $0) }
        VStack(alignment: .leading, spacing: 6) {
            Divider().overlay(Color.white.opacity(0.15))
            Label(answer.plan_note ?? "Plan changes", systemImage: "wand.and.stars").font(.subheadline.weight(.semibold))
            if let preview {
                ForEach(preview.applied, id: \.self) { Label($0, systemImage: "checkmark").font(.caption).foregroundStyle(.secondary) }
                ForEach(preview.skipped, id: \.self) { Label($0, systemImage: "xmark").font(.caption).foregroundStyle(.orange) }
            } else {
                Text("No active plan to apply these to.").font(.caption).foregroundStyle(.secondary)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.orange) }
            if entry.planApplied == true {
                Label("Applied to the plan", systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(.green)
            } else if let preview, !preview.applied.isEmpty {
                Button("Apply to plan") { error = session.applyPlanEdits(entry: entry) }
                    .buttonStyle(.borderedProminent).tint(Color(hex: "#0a84ff")).font(.subheadline)
            }
        }
    }
}

/// An iMessage-style bubble: one outline, with the tail grown out of the
/// bottom corner on its side so nothing overlaps or notches.
struct Bubble: Shape {
    enum Tail { case left, right }
    var tail: Tail

    func path(in rect: CGRect) -> Path {
        let r: CGFloat = min(18, rect.height / 2)
        var p = Path()
        if tail == .right {
            p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
            p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - 11))
            // Tail: a soft flick out to the right, back in along the bottom.
            p.addQuadCurve(to: CGPoint(x: rect.maxX + 6, y: rect.maxY), control: CGPoint(x: rect.maxX + 1, y: rect.maxY - 3))
            p.addQuadCurve(to: CGPoint(x: rect.maxX - 9, y: rect.maxY), control: CGPoint(x: rect.maxX - 2, y: rect.maxY + 1))
            p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
            p.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
            p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            p.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        } else {
            p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
            p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
            p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
            p.addLine(to: CGPoint(x: rect.minX + 9, y: rect.maxY))
            p.addQuadCurve(to: CGPoint(x: rect.minX - 6, y: rect.maxY), control: CGPoint(x: rect.minX + 2, y: rect.maxY + 1))
            p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - 11), control: CGPoint(x: rect.minX - 1, y: rect.maxY - 3))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            p.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        }
        p.closeSubpath()
        return p
    }
}

struct FoodItemEditor: View {
    @State var item: FoodLogResponse.Item
    var onSave: (FoodLogResponse.Item) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $item.name)
                TextField("Portion", text: $item.portion)
                row("Calories", value: $item.kcal, unit: "kcal")
                row("Protein", value: $item.protein_g, unit: "g")
                row("Carbs", value: $item.carbs_g, unit: "g")
                row("Fat", value: $item.fat_g, unit: "g")
            }
            .navigationTitle("Edit item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { onSave(item); dismiss() } }
            }
        }
        .presentationDetents([.medium])
    }

    private func row(_ title: String, value: Binding<Double>, unit: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("", value: value, format: .number.precision(.fractionLength(0))).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90)
            Text(unit).foregroundStyle(.secondary)
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onImage(image) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
