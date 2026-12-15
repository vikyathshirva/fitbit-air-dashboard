import Combine
import Foundation
import WebKit

/// Receives the insights model that the web app streams while the native
/// sheet is open, and sends user actions back.
///
/// JavaScript contract (the injected `userScript` defines both sides):
///   window.pulseInsights   EventTarget with open: Bool and post(message)
///   messages: {type:'open', model, history}, {type:'update', model}, {type:'history', history}
///   native calls window.__pulseInsights.action(name) with
///   'closed' | 'recovery' | 'session' | 'profile' | 'clearHistory'
final class InsightsBridge: NSObject, ObservableObject, WKScriptMessageHandler {
    weak var webView: WKWebView?
    @Published var model: InsightsModel?
    @Published var history: [SessionRecord] = []
    /// Set when the profile row is tapped; the sheet's onDismiss opens the profile editor.
    var pendingProfile = false
    @Published var isPresented = false {
        didSet { if oldValue && !isPresented { send("closed") } }
    }

    static let userScript = WKUserScript(
        source: """
        (() => {
          const bridge = new EventTarget();
          bridge.open = false;
          bridge.post = (message) => window.webkit.messageHandlers.pulseInsights.postMessage(message);
          window.__pulseInsights = {
            action(name) { bridge.dispatchEvent(new CustomEvent('action', { detail: name })); },
          };
          window.pulseInsights = bridge;
        })();
        """,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
    )

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "open":
            model = decode(body["model"]) ?? model
            history = decode(body["history"]) ?? history
            isPresented = true
        case "update":
            if var next: InsightsModel = decode(body["model"]) {
                if next.recovery.points == nil { next.recovery.points = model?.recovery.points }
                model = next
            }
        case "history":
            history = decode(body["history"]) ?? []
        default:
            break
        }
    }

    func send(_ action: String) {
        webView?.evaluateJavaScript("window.__pulseInsights.action('\(action)')")
    }

    private func decode<T: Decodable>(_ value: Any?) -> T? {
        guard let value, !(value is NSNull), JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}

struct InsightsModel: Decodable {
    var state: String
    var previewing: Bool
    var recording: Bool
    var tracked: String
    var average: Double?
    var effort: Double?
    var load: Double?
    var kcal: Double?
    var profileSummary: String
    var note: String
    var running: Bool
    var countdown: String
    var recovery: RecoveryModel
    var session: SessionButton
}

struct RecoveryModel: Decodable {
    var status: String
    var help: String
    var actionLabel: String
    var actionEnabled: Bool
    var actionVisible: Bool
    var hasData: Bool
    var finish: Double?
    var afterOne: String
    var afterTwo: String
    var points: [RecoveryPoint]?
}

struct RecoveryPoint: Decodable, Identifiable {
    var elapsed: Double
    var bpm: Double
    var breakBefore: Bool?
    var id: Double { elapsed }
}

struct SessionButton: Decodable {
    var visible: Bool
    var recording: Bool
    var paused: Bool?
    var label: String
    var pauseLabel: String?
}

struct SessionRecord: Decodable, Identifiable {
    var ended: Double
    var started: Double?
    var source: String?
    var tracked: Double
    var average: Double?
    var kcal: Double?
    var load: Double?
    var changes: [Double?]
    var high: Double?
    var low: Double?
    var zones: [ZoneTime]
    var id: Double { ended }

    var endedDate: Date { Date(timeIntervalSince1970: ended / 1000) }
    var sourceName: String? {
        switch source {
        case "watch": return "Apple Watch"
        case "fitbit": return "Fitbit Air"
        default: return nil
        }
    }
}

struct ZoneTime: Decodable, Identifiable {
    var name: String
    var range: String
    var color: String
    var seconds: Double
    var id: String { name }
}

enum Format {
    static func duration(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded(.down))
        let hours = whole / 3600, minutes = whole / 60 % 60, remainder = whole % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, remainder)
            : String(format: "%02d:%02d", minutes, remainder)
    }

    static func change(_ value: Double?) -> String {
        guard let value else { return "No data" }
        let arrow = value > 0 ? "↓ " : value < 0 ? "↑ " : ""
        return arrow + String(Int(abs(value))) + " bpm"
    }

    static func number(_ value: Double?, decimals: Int = 0) -> String {
        guard let value else { return "—" }
        return decimals == 0 ? String(Int(value.rounded())) : String(format: "%.\(decimals)f", value)
    }
}
