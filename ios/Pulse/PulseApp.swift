import SwiftUI
import WebKit

@main
struct PulseApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
        }
    }
}

struct MonitorView: View {
    @EnvironmentObject private var health: HealthStore
    @EnvironmentObject private var coach: CoachSession
    @EnvironmentObject private var foodSession: CompanionSession
    @StateObject private var bluetooth = HeartRateBridge()
    @StateObject private var watch = WatchBridge()
    @StateObject private var insights = InsightsBridge()
    @StateObject private var settings = SettingsBridge()
    @StateObject private var live = LiveBridge()

    var body: some View {
        WebMonitor(bridge: bluetooth, watch: watch, insights: insights, settings: settings, live: live)
            .ignoresSafeArea(edges: [.top, .horizontal])
            .background(Color.black.ignoresSafeArea())
            .onAppear {
                WatchContext.shared.push = { [weak watch] context in watch?.pushContext(context) }
                WatchContext.shared.nudge = { [weak watch] payload in watch?.nudge(payload) }
                let updater: ([String: Any]) -> Void = { values in settings.call("updateProfile", argument: values) { _ in } }
                coach.session.webProfileUpdater = updater
                foodSession.webProfileUpdater = updater
            }
            .onChange(of: health.stepsToday ?? -1, initial: true) { _, steps in
                guard steps >= 0 else { return }
                insights.webView?.evaluateJavaScript("window.__pulseSteps && window.__pulseSteps(\(Int(steps)))")
            }
            .sheet(isPresented: $insights.isPresented, onDismiss: {
                if insights.pendingProfile {
                    insights.pendingProfile = false
                    insights.send("profile")
                }
            }) {
                InsightsView(bridge: insights)
            }
            .sheet(item: $settings.profile) { draft in
                ProfileView(bridge: settings, draft: draft)
            }
            .sheet(item: $settings.zones) { draft in
                ZonesView(bridge: settings, draft: draft)
            }
            .sheet(isPresented: Binding(
                get: { bluetooth.isScanning },
                set: { if !$0 { bluetooth.cancelScan() } }
            )) {
                NavigationStack {
                    List {
                        Section {
                            ForEach(bluetooth.sensors) { sensor in
                                Button(sensor.name) { bluetooth.choose(sensor) }
                            }
                            HStack {
                                ProgressView()
                                Text("Looking for nearby sensors…").foregroundStyle(.secondary)
                            }
                        } footer: {
                            Text("In Google Health, open Connections › Fitbit Air › Share heart rate, then tap Get started.")
                        }
                    }
                    .navigationTitle("Select your Fitbit")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { bluetooth.cancelScan() }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
    }
}

struct WebMonitor: UIViewRepresentable {
    let bridge: HeartRateBridge
    let watch: WatchBridge
    let insights: InsightsBridge
    let settings: SettingsBridge
    let live: LiveBridge

    func makeCoordinator() -> Dashboard {
        Dashboard()
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = context.coordinator.configuration(bluetooth: bridge, watch: watch, insights: insights, settings: settings, live: live)
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.scrollView.isScrollEnabled = false
        // No pinch, double-tap zoom, bounce or long-press callouts: it should feel native.
        web.scrollView.bouncesZoom = false
        web.scrollView.bounces = false
        web.scrollView.minimumZoomScale = 1
        web.scrollView.maximumZoomScale = 1
        web.scrollView.pinchGestureRecognizer?.isEnabled = false
        web.allowsLinkPreview = false
        for recognizer in web.scrollView.gestureRecognizers ?? [] where recognizer is UIPinchGestureRecognizer { recognizer.isEnabled = false }
        web.isOpaque = false
        web.backgroundColor = .black
        bridge.webView = web
        watch.webView = web
        insights.webView = web
        settings.webView = web
        web.load(URLRequest(url: Dashboard.index))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// Give the bundled web app a single local origin for root-relative assets and ES modules.
/// Only the dashboard may navigate in the web view that has access to the two bridges.
final class Dashboard: NSObject, WKURLSchemeHandler, WKNavigationDelegate {
    static let index = URL(string: "pulse://app/index.html")!
    private let assets = [
        "/index.html": "text/html",
        "/style.css": "text/css",
        "/app.js": "text/javascript",
        "/charts.js": "text/javascript",
        "/metrics.js": "text/javascript",
        "/report.html": "text/html",
        "/report.js": "text/javascript",
        "/report.css": "text/css",
        "/pulse.svg": "image/svg+xml",
    ]

    func configuration(bluetooth: WKScriptMessageHandlerWithReply, watch: WKScriptMessageHandler,
                       insights: WKScriptMessageHandler, settings: WKScriptMessageHandler,
                       live: WKScriptMessageHandler) -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        let content = config.userContentController
        content.addScriptMessageHandler(bluetooth, contentWorld: .page, name: "pulseBluetooth")
        content.addUserScript(HeartRateBridge.userScript)
        content.add(watch, name: "pulseWatch")
        content.addUserScript(WatchBridge.userScript)
        content.add(insights, name: "pulseInsights")
        content.addUserScript(InsightsBridge.userScript)
        content.add(settings, name: "pulseSettings")
        content.addUserScript(SettingsBridge.userScript)
        content.add(live, name: "pulseLive")
        content.addUserScript(LiveBridge.userScript)
        content.addUserScript(WKUserScript(source: """
            (() => {
              const meta = document.querySelector('meta[name=viewport]') || document.createElement('meta');
              meta.name = 'viewport';
              meta.content = 'width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover';
              if (!meta.parentNode) document.head.appendChild(meta);
              const style = document.createElement('style');
              style.textContent = 'html,body{touch-action:manipulation;-webkit-user-select:none;-webkit-touch-callout:none;overscroll-behavior:none}input,textarea{-webkit-user-select:text}';
              document.head.appendChild(style);
              let lastTouch = 0;
              document.addEventListener('touchend', (event) => {
                const now = Date.now();
                if (now - lastTouch < 350 && !event.target.closest('button,input,select,a,label,summary')) event.preventDefault();
                lastTouch = now;
              }, { passive: false });
              document.addEventListener('gesturestart', (event) => event.preventDefault(), { passive: false });
            })();
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        config.setURLSchemeHandler(self, forURLScheme: "pulse")
        return config
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, url.host == Self.index.host,
              let mime = assets[url.path],
              let file = Bundle.main.url(forResource: url.lastPathComponent, withExtension: nil, subdirectory: "public")
        else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        do {
            let data = try Data(contentsOf: file)
            task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count,
                                        textEncodingName: "utf-8"))
            task.didReceive(data)
            task.didFinish()
        } catch {
            task.didFailWithError(error)
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if let url = action.request.url, url.scheme == Self.index.scheme, url.host == Self.index.host,
           url.pathExtension == "html", action.targetFrame?.isMainFrame == true {
            return .allow
        }
        if action.navigationType == .linkActivated, let url = action.request.url, url.scheme == "https" {
            await UIApplication.shared.open(url)
        }
        return .cancel
    }
}
