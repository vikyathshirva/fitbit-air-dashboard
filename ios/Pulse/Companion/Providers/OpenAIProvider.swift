import Foundation
import Security

/// OpenAI Responses API with the user's own key. Runs in the background,
/// takes images natively, and asks for the reply in JSON schema mode.
final class OpenAIProvider: AIProvider {
    let name = "OpenAI API"
    let acceptsImages = true
    let acceptsLongPrompts = true

    static let keyAccount = "companion.openai.key"
    static var model: String {
        get { UserDefaults.standard.string(forKey: "companion.openai.model") ?? "gpt-4.1-mini" }
        set { UserDefaults.standard.set(newValue, forKey: "companion.openai.model") }
    }

    /// Keychain first, then the gitignored Secrets.swift.
    static var key: String? {
        if let stored = Keychain.read(OpenAIProvider.keyAccount), !stored.isEmpty { return stored }
        let compiled = Secrets.openAIKey
        return compiled.hasPrefix("sk-") ? compiled : nil
    }

    static var isConfigured: Bool { key != nil }

    /// USD per million tokens (input, output), from the pricing page, Dec 2026.
    static let prices: [String: (Double, Double)] = ["gpt-4.1-mini": (0.40, 1.60), "gpt-4.1": (2.00, 8.00), "gpt-5-mini": (0.45, 3.60)]

    func send(_ request: AIRequest) async throws -> AIReply {
        guard let key = OpenAIProvider.key else { throw FactoryError.provider("Add your OpenAI API key in Settings.") }
        var content: [[String: Any]] = [["type": "input_text", "text": request.prompt]]
        for image in request.images {
            content.append(["type": "input_image", "image_url": "data:image/jpeg;base64," + image.base64EncodedString(), "detail": "low"])
        }
        let body: [String: Any] = [
            "model": OpenAIProvider.model,
            "input": [["role": "user", "content": content]],
            "text": ["format": ["type": "json_object"]],
            "max_output_tokens": request.maxOutputTokens,
            "store": false,
        ]
        var urlRequest = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 180
        urlRequest.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: body)
        var data: Data
        var response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: urlRequest)
        } catch let error as URLError where [.networkConnectionLost, .timedOut, .notConnectedToInternet].contains(error.code) {
            // One more try after a dropped connection.
            try? await Task.sleep(for: .seconds(2))
            (data, response) = try await URLSession.shared.data(for: urlRequest)
        }
        guard let http = response as? HTTPURLResponse else { throw FactoryError.provider("No response from OpenAI.") }
        let object = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard http.statusCode == 200 else {
            let message = ((object["error"] as? [String: Any])?["message"] as? String) ?? "OpenAI returned HTTP \(http.statusCode)."
            throw FactoryError.provider(message)
        }
        // output[].content[].text for message items.
        var text = ""
        for item in object["output"] as? [[String: Any]] ?? [] where item["type"] as? String == "message" {
            for part in item["content"] as? [[String: Any]] ?? [] {
                if let fragment = part["text"] as? String { text += fragment }
            }
        }
        guard !text.isEmpty else { throw FactoryError.provider("OpenAI sent an empty reply.") }
        if (object["status"] as? String) == "incomplete" || ((object["incomplete_details"] as? [String: Any])?["reason"] as? String) == "max_output_tokens" {
            throw FactoryError.provider("The reply was cut off before the end. Try a shorter plan, or split it into weeks.")
        }
        let usage = object["usage"] as? [String: Any] ?? [:]
        let input = usage["input_tokens"] as? Int ?? 0, output = usage["output_tokens"] as? Int ?? 0
        let price = OpenAIProvider.prices[OpenAIProvider.model] ?? (2.0, 8.0)
        return AIReply(text: text, inputTokens: input, outputTokens: output, costUSD: Double(input) * price.0 / 1e6 + Double(output) * price.1 / 1e6)
    }
}

/// Minimal Keychain storage for the API key.
enum Keychain {
    private static let service = "com.vikyathshirva.pulse.companion"

    static func read(_ account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, account: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var item = base
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}
