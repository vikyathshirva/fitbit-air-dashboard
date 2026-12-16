import PhotosUI
import SwiftUI
import UIKit

/// The food chat: type what you ate, attach a photo, a camera shot or a PDF,
/// get item cards back, fix portions, log. Replies come only as cards.
struct FoodChatView: View {
    @EnvironmentObject private var store: FoodStore
    @EnvironmentObject private var session: CompanionSession
    @State private var text = ""
    @State private var attachments: [Attachment] = []
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var showDay = false
    @State private var showSettings = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            if session.entries.isEmpty { intro }
                            ForEach(session.entries) { entry in
                                ChatEntryView(entry: entry).id(entry.id)
                            }
                        }
                        .padding(16)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onTapGesture { focused = false }
                    .onChange(of: session.entries.count) { _, _ in
                        if let last = session.entries.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                    }
                }
                composer
            }
            .background(Color.black)
            .navigationTitle("Food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button { showSettings = true } label: { Image(systemName: "gearshape") } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showDay = true } label: { Label(dayLabel, systemImage: "chart.pie") }
                }
            }
            .onAppear {
                #if targetEnvironment(simulator)
                let arguments = ProcessInfo.processInfo.arguments
                if arguments.contains("-demoChat"), session.entries.isEmpty {
                    Task { await session.send("chicken shawarma wrap and a mango lassi", attachments: []) }
                }
                if arguments.contains("-showDay") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { showDay = true } }
                #endif
            }
            .sheet(isPresented: $showDay) { DayView() }
            .sheet(isPresented: $showSettings) { CompanionSettingsView() }
            .sheet(isPresented: $showCamera) { CameraPicker { image in attachments.append(.image(image, name: "Camera")) } }
            .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focused = false }
                }
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.pdf]) { result in
                if case .success(let url) = result {
                    let copy = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
                    _ = url.startAccessingSecurityScopedResource()
                    try? FileManager.default.removeItem(at: copy)
                    if (try? FileManager.default.copyItem(at: url, to: copy)) != nil { attachments.append(.pdf(copy)) }
                    url.stopAccessingSecurityScopedResource()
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

    private var dayLabel: String {
        let balance = store.balance()
        if let remaining = balance.remaining { return "\(Int(remaining.rounded())) left" }
        return "\(Int(balance.intake.rounded())) kcal"
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What did you eat?").font(.title3.weight(.semibold))
            Text("Type it, or add a photo of a label or menu, or a PDF. You get the items back with calories and macros to check before logging. Replies are estimates.")
                .font(.footnote).foregroundStyle(.secondary)
            Text(session.provider is ShortcutProvider
                 ? "Uses your ChatGPT subscription through the Pulse Ask shortcut. Set it up once in Settings."
                 : "Uses the OpenAI API with your key, in the background. Photos of food are understood directly.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.top, 8)
    }

    private var composer: some View {
        VStack(spacing: 8) {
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
            HStack(alignment: .bottom, spacing: 10) {
                Menu {
                    Button { showPhotos = true } label: { Label("Photo library", systemImage: "photo") }
                    Button { showCamera = true } label: { Label("Camera", systemImage: "camera") }
                    Button { showFiles = true } label: { Label("PDF", systemImage: "doc") }
                } label: {
                    Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(Color(white: 0.75))
                }
                TextField("What did you eat?", text: $text, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($focused)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
                Button(action: send) {
                    Image(systemName: session.busy ? "hourglass" : "arrow.up.circle.fill").font(.title2)
                        .foregroundStyle(canSend ? Color(hex: "#ff3547") : Color(white: 0.4))
                }
                .disabled(!canSend)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .padding(.top, 8)
        .background(Color(white: 0.06))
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

/// One line of the chat: what the user sent, or a typed card back.
struct ChatEntry: Identifiable {
    enum Content {
        case user(text: String, attachments: [String])
        case working(String)
        case food(FoodLogResponse, logged: Bool)
        case answer(AnswerResponse)
        case referral
        case failure(String)
    }
    let id = UUID()
    var content: Content
    var rid: String?
}

struct ChatEntryView: View {
    let entry: ChatEntry
    @EnvironmentObject private var session: CompanionSession

    var body: some View {
        switch entry.content {
        case .user(let text, let attachments):
            HStack {
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 4) {
                    if !text.isEmpty { Text(text) }
                    ForEach(attachments, id: \.self) { Label($0, systemImage: "paperclip").font(.caption) }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Color(hex: "#ff3547").opacity(0.85), in: RoundedRectangle(cornerRadius: 16))
            }
        case .working(let status):
            HStack(spacing: 8) { ProgressView(); Text(status).font(.footnote).foregroundStyle(.secondary) }
        case .food(let response, let logged):
            FoodCard(entry: entry, response: response, logged: logged)
        case .answer(let answer):
            card {
                if let headline = answer.headline { Text(headline).font(.headline) }
                ForEach(answer.points ?? [], id: \.self) { Label($0, systemImage: "circle.fill").labelStyle(.titleOnly).font(.subheadline) }
                if let sources = answer.sources, !sources.isEmpty { Text(sources.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                if let confidence = answer.confidence { Text("Confidence " + confidence.rawValue).font(.caption).foregroundStyle(.secondary) }
            }
        case .referral:
            card {
                Label("That's one for a clinician", systemImage: "stethoscope").font(.headline)
                Text("Pulse doesn't give medical advice. For symptoms, conditions or medication, speak to a doctor or pharmacist.").font(.subheadline)
            }
        case .failure(let message):
            card {
                Label("Couldn't read that", systemImage: "exclamationmark.triangle").font(.headline).foregroundStyle(.orange)
                Text(message).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) { content() }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(response.mealKind?.capitalized ?? "Meal").font(.headline)
                Spacer()
                Text("\(Int(total.rounded())) kcal").font(.headline.monospacedDigit())
            }
            ForEach(Array(response.items.enumerated()), id: \.offset) { index, item in
                Button { if !logged { editing = item } } label: {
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
                .contextMenu { if !logged { Button("Remove", role: .destructive) { response.items.remove(at: index) } } }
            }
            if let unresolved = response.unresolved, !unresolved.isEmpty {
                Text("Not recognised: " + unresolved.joined(separator: ", ")).font(.caption).foregroundStyle(.orange)
            }
            if let question = response.question, !question.isEmpty {
                Text(question).font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                Text("Estimates · tap an item to edit").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                if logged {
                    Label("Logged", systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(.green)
                } else {
                    Button("Log") { session.log(entry: entry, response: response) }
                        .buttonStyle(.borderedProminent).tint(Color(hex: "#ff3547"))
                        .disabled(response.items.isEmpty)
                }
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
        .sheet(item: $editing) { item in
            FoodItemEditor(item: item) { updated in
                if let index = response.items.firstIndex(where: { $0.id == item.id }) { response.items[index] = updated }
            }
        }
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
