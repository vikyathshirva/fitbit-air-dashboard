import Combine
import Foundation
import WebKit

/// Opens the native profile and zones sheets on request from the web app and
/// hands edited values back. Validation stays in JavaScript so the web and
/// native editors enforce identical rules.
///
/// JavaScript contract (the injected `userScript` defines both sides):
///   window.pulseSettings   object with post(message) and handlers {saveProfile, clearProfile, saveZones}
///   messages: {type:'profile', profile}, {type:'zones', zones, starts}
///   native calls window.__pulseSettings.saveProfile(json) / clearProfile() / saveZones(json);
///   each returns '' on success or an error message.
final class SettingsBridge: NSObject, ObservableObject, WKScriptMessageHandler {
    weak var webView: WKWebView?
    @Published var profile: ProfileDraft?
    @Published var zones: ZonesDraft?

    static let userScript = WKUserScript(
        source: """
        (() => {
          const bridge = { handlers: {} };
          bridge.post = (message) => window.webkit.messageHandlers.pulseSettings.postMessage(message);
          const call = (name, value) => bridge.handlers[name] ? bridge.handlers[name](value) ?? '' : 'Pulse is still loading.';
          window.__pulseSettings = {
            saveProfile(profile) { return call('saveProfile', profile); },
            updateProfile(values) { return call('updateProfile', values); },
            clearProfile() { return call('clearProfile'); },
            saveZones(starts) { return call('saveZones', starts); },
          };
          window.pulseSettings = bridge;
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
    )

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "profile":
            if let draft: ProfileDraft = decode(body["profile"]) { profile = draft }
        case "zones":
            if let draft: ZonesDraft = decode(body) { zones = draft }
        default:
            break
        }
    }

    /// Runs a bridge function and reports its returned error text, if any.
    func call(_ function: String, argument: Any? = nil, completion: @escaping (String?) -> Void) {
        var javascript = "window.__pulseSettings.\(function)("
        if let argument, JSONSerialization.isValidJSONObject(argument),
           let data = try? JSONSerialization.data(withJSONObject: argument),
           let json = String(data: data, encoding: .utf8) {
            javascript += json
        }
        javascript += ")"
        webView?.evaluateJavaScript(javascript) { result, error in
            if let error {
                completion(error.localizedDescription)
            } else if let text = result as? String, !text.isEmpty {
                completion(text)
            } else {
                completion(nil)
            }
        }
    }

    private func decode<T: Decodable>(_ value: Any?) -> T? {
        guard let value, !(value is NSNull), JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}

struct ProfileDraft: Decodable, Identifiable {
    var kg: Double?
    var resting: Double?
    var maximum: Double?
    var restTarget: Double?
    var restDefault: Double?
    var restMode: String?
    var restCap: Double?
    var remember: Bool
    var requireCalories: Bool
    var hasProfile: Bool
    var demoHint: Bool
    var id: String { "profile" }
}

struct ZonesDraft: Decodable, Identifiable {
    struct Zone: Decodable, Identifiable {
        var name: String
        var color: String
        var start: Double
        var id: String { name }
    }
    var zones: [Zone]
    var id: String { "zones" }
}
