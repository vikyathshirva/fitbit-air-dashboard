import Foundation
import SwiftUI

/// The chat transcript and the request pipeline: classify, build, send,
/// validate, render a card; log a card into the store on request.
@MainActor
final class CompanionSession: ObservableObject {
    @Published private(set) var entries: [ChatEntry] = []
    @Published private(set) var busy = false
    let log = PromptLog()
    private let store: FoodStore
    private(set) var provider: AIProvider

    init(store: FoodStore, provider: AIProvider) {
        self.store = store
        self.provider = provider
    }

    func use(_ provider: AIProvider) { self.provider = provider }

    private func context() -> PromptContext {
        let balance = store.balance()
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return PromptContext(profile: store.profile, eatenKcal: balance.intake, targetKcal: balance.target ?? 0,
                             localTime: formatter.string(from: .now), cuisineHint: store.profile.cuisineHint)
    }

    func send(_ text: String, attachments: [Attachment]) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        entries.append(ChatEntry(content: .user(text: text, attachments: attachments.map(\.label))))
        let workingIndex = entries.count
        entries.append(ChatEntry(content: .working(attachments.isEmpty ? "Asking…" : "Reading the attachment…")))
        var attachmentText = ""
        for attachment in attachments {
            let extracted = await attachment.extractText()
            if !extracted.isEmpty { attachmentText += (attachmentText.isEmpty ? "" : "\n\n") + extracted }
        }
        let hasPhotoWithoutText = attachments.contains { if case .image = $0 { return true } else { return false } } && attachmentText.isEmpty
        if hasPhotoWithoutText, !provider.acceptsImages {
            replace(at: workingIndex, with: .failure("No readable text in that photo, and the shortcut can't look at images. Describe the food instead, or switch to the API provider in Settings."))
            return
        }
        let images = provider.acceptsImages ? attachments.compactMap(\.jpegData) : []
        let intent = PromptFactory.classify(text.isEmpty ? attachmentText : text)
        let rid = PromptFactory.newRid()
        entries[workingIndex].rid = rid
        if intent == .other {
            replace(at: workingIndex, with: .referral)
            return
        }
        replace(at: workingIndex, with: .working(provider is ShortcutProvider ? "Waiting for the Pulse Ask shortcut…" : "Asking \(provider.name)…"))
        do {
            switch intent {
            case .question:
                let prompt = PromptFactory.questionPrompt(rid: rid, context: context(), text: text)
                let answer = try await PromptFactory.request(prompt, rid: rid, intent: .question, provider: provider, images: images, log: log, as: AnswerResponse.self)
                replace(at: workingIndex, with: answer.kind == "answer" ? .answer(answer) : answer.kind == "medical-referral" ? .referral : .failure("That isn't something Pulse answers; ask about food, training, sleep or recovery."))
            default:
                let prompt = PromptFactory.foodPrompt(rid: rid, context: context(), text: text.isEmpty ? "See the attached text." : text, attachmentText: attachmentText)
                let response = try await PromptFactory.request(prompt, rid: rid, intent: .food, provider: provider, images: images, log: log, as: FoodLogResponse.self)
                if response.kind == "medical-referral" { replace(at: workingIndex, with: .referral) }
                else { replace(at: workingIndex, with: .food(response, logged: false)) }
            }
        } catch {
            replace(at: workingIndex, with: .failure(error.localizedDescription))
        }
    }

    func log(entry: ChatEntry, response: FoodLogResponse) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        var sourceText = ""
        if index > 0, case .user(let text, _) = entries[index - 1].content { sourceText = text }
        let meal = store.log(response, sourceText: sourceText, attachmentNote: nil, provider: provider.name)
        entries[index].content = .food(response, logged: true)
        Task {
            let ids = await HealthWriter.shared.write(meal)
            if !ids.isEmpty {
                meal.healthSampleIds = ids
                store.touch()
            }
        }
    }

    private func replace(at index: Int, with content: ChatEntry.Content) {
        guard index < entries.count else { return }
        entries[index].content = content
    }
}
