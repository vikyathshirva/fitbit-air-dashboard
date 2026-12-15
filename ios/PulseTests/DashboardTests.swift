import WebKit
import XCTest
@testable import Pulse

/// Use the bundled dashboard and injected scripts. Only the radios are simulated.
@MainActor
final class DashboardTests: XCTestCase {
    func testHeartRateSources() async throws {
        let dashboard = Dashboard()
        let radio = SimulatedRadio()
        let config = dashboard.configuration(bluetooth: radio, watch: radio, insights: InsightsBridge(), settings: SettingsBridge(), live: LiveBridge())
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        web.navigationDelegate = dashboard
        web.load(URLRequest(url: Dashboard.index))

        func check(_ expression: String, line: UInt = #line) async throws {
            for _ in 0..<100 {
                if try await web.evaluateJavaScript(expression) as? Bool == true { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTFail("Dashboard did not reach \(expression)", line: line)
        }

        try await check("document.title === 'Pulse · Preview' && !document.getElementById('source').hidden")
        let pair = "document.getElementById('pair').click()"
        let state = "document.getElementById('monitor').dataset.state"
        let label = "document.getElementById('bpm').getAttribute('aria-label')"
        let watch = "document.querySelector('[value=watch]')"

        // A failed scan should return control to the user and allow a retry.
        radio.failScan = true
        try await web.evaluateJavaScript(pair)
        try await check("\(state) === 'preview' && !document.getElementById('message').hidden")
        radio.failScan = false
        try await web.evaluateJavaScript(pair)
        try await check("\(state) === 'waiting' && \(watch).disabled")
        XCTAssertEqual(radio.commands, ["scan", "scan", "connect"])

        func reading(_ bytes: [UInt8]) async throws {
            _ = try await web.callAsyncJavaScript("window.__pulseBle.value(bytes)",
                                                   arguments: ["bytes": bytes], contentWorld: .page)
        }
        try await reading([0, 80])
        try await check("\(label).includes('80 beats')")
        try await reading([4, 80]) // Supported contact sensor, no skin contact.
        try await check("\(state) === 'waiting'")
        try await reading([1, 44]) // Missing high byte.
        try await check("\(state) === 'waiting'")
        try await reading([7, 44, 1])
        try await check("\(label).includes('300 beats')")
        try await web.evaluateJavaScript("window.__pulseBle.lost()")
        try await check("\(state) === 'disconnected' && !\(watch).disabled")

        try await web.evaluateJavaScript("\(watch).click(); \(pair)")
        try await check("\(state) === 'waiting'")
        try await web.evaluateJavaScript("window.__pulseWatch.value(112, true); window.__pulseBle.value([0, 72])")
        try await check("\(label).includes('112 beats')")
        try await web.evaluateJavaScript(pair)
        try await check("\(state) === 'disconnected' && !\(watch).disabled")
        XCTAssertEqual(radio.commands.suffix(2), ["start", "stop"])
    }
}

private final class SimulatedRadio: NSObject, WKScriptMessageHandlerWithReply, WKScriptMessageHandler {
    var failScan = false
    var commands: [String] = []

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        let command = message.body as? String ?? ""
        commands.append(command)
        replyHandler(nil, failScan && command == "scan" ? "No sensor" : nil)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        commands.append(type)
        if type == "start", let id = body["id"] as? Int {
            message.webView?.evaluateJavaScript("window.__pulseWatch.resolve(\(id))")
        }
    }
}
