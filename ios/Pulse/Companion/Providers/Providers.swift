import Foundation
import UIKit

struct AIRequest {
    var rid: String
    var prompt: String
    var images: [Data] = []
    /// Output budget; plans need far more than a meal.
    var maxOutputTokens = 1500
}

struct AIReply {
    var text: String
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var costUSD: Double = 0
}

protocol AIProvider {
    var name: String { get }
    var acceptsImages: Bool { get }
    var acceptsLongPrompts: Bool { get }
    func send(_ request: AIRequest) async throws -> AIReply
}

/// ChatGPT on the user's own subscription, through a "Pulse Ask" shortcut
/// that runs the Ask ChatGPT action and returns its output to the app via
/// x-callback-url. One request at a time; the app waits for the callback.
@MainActor
final class ShortcutProvider: AIProvider, ObservableObject {
    static let shared = ShortcutProvider()
    static let scheme = "pulseapp"

    let name = "ChatGPT shortcut"
    let acceptsImages = false
    let acceptsLongPrompts = false

    @Published var shortcutName: String = UserDefaults.standard.string(forKey: "companion.shortcutName") ?? "Pulse Ask" {
        didSet { UserDefaults.standard.set(shortcutName, forKey: "companion.shortcutName") }
    }
    @Published private(set) var pendingRid: String?
    private var continuation: CheckedContinuation<String, Error>?
    private var timeout: Task<Void, Never>?

    var isInstalledHint: Bool { UIApplication.shared.canOpenURL(URL(string: "shortcuts://")!) }

    func send(_ request: AIRequest) async throws -> AIReply {
        AIReply(text: try await sendText(request))
    }

    private func sendText(_ request: AIRequest) async throws -> String {
        guard continuation == nil else { throw FactoryError.provider("Another request is still waiting for the shortcut.") }
        var components = URLComponents(string: "shortcuts://x-callback-url/run-shortcut")!
        components.queryItems = [
            URLQueryItem(name: "name", value: shortcutName),
            URLQueryItem(name: "input", value: "text"),
            URLQueryItem(name: "text", value: request.prompt),
            URLQueryItem(name: "x-success", value: "\(ShortcutProvider.scheme)://ai/ok?rid=\(request.rid)"),
            URLQueryItem(name: "x-error", value: "\(ShortcutProvider.scheme)://ai/err?rid=\(request.rid)"),
            URLQueryItem(name: "x-cancel", value: "\(ShortcutProvider.scheme)://ai/cancel?rid=\(request.rid)"),
        ]
        guard let url = components.url else { throw FactoryError.provider("Could not build the shortcut link.") }
        pendingRid = request.rid
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            self.timeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(60))
                self?.finish(.failure(FactoryError.timeout))
            }
            UIApplication.shared.open(url) { opened in
                if !opened { self.finish(.failure(FactoryError.provider("Shortcuts could not be opened. Install the Pulse Ask shortcut first."))) }
            }
        }
    }

    /// Called from onOpenURL for pulseapp://ai/...
    func handle(_ url: URL) -> Bool {
        guard url.scheme == ShortcutProvider.scheme, url.host == "ai" else { return false }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        switch url.path {
        case "/ok":
            finish(.success(value("result") ?? value("text") ?? ""))
        case "/err":
            finish(.failure(FactoryError.provider(value("errorMessage") ?? "The shortcut reported an error.")))
        default:
            finish(.failure(FactoryError.cancelled))
        }
        return true
    }

    private func finish(_ result: Result<String, Error>) {
        timeout?.cancel()
        timeout = nil
        pendingRid = nil
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: result)
    }
}

/// Canned replies for tests and the simulator (`-fakeProvider`).
final class FakeProvider: AIProvider {
    let name = "Fake"
    let acceptsImages = true
    let acceptsLongPrompts = true
    var replies: [String]
    var delay: Double

    init(replies: [String] = [], delay: Double = 0.4) {
        self.replies = replies
        self.delay = delay
    }

    func send(_ request: AIRequest) async throws -> AIReply {
        try? await Task.sleep(for: .seconds(delay))
        if !replies.isEmpty { return AIReply(text: replies.removeFirst()) }
        // Echo the schema example with the request's rid.
        guard var example = Contracts.example("food-log", as: FoodLogResponse.self) else { return AIReply(text: "{}") }
        example.rid = request.rid
        let data = try JSONEncoder().encode(example)
        return AIReply(text: String(decoding: data, as: UTF8.self), inputTokens: 1800, outputTokens: 250, costUSD: 0.0011)
    }
}
