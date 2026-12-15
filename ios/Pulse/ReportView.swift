import SwiftUI
import WebKit

/// Shows the web session report inside the app and exports it as a PDF
/// through the share sheet. The report page reads the session from the same
/// local storage the dashboard uses, so the two always agree.
struct ReportView: View {
    let record: SessionRecord
    @State private var webView = WKWebView(frame: .zero, configuration: ReportView.configuration())
    @State private var pdf: URL?
    @State private var exporting = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ReportWeb(webView: webView, record: record)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Session report")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        if let pdf {
                            ShareLink(item: pdf, preview: SharePreview("Pulse session report", image: Image(systemName: "waveform.path.ecg")))
                        } else {
                            Button {
                                export()
                            } label: {
                                if exporting { ProgressView() } else { Label("PDF", systemImage: "square.and.arrow.up") }
                            }
                            .disabled(exporting)
                        }
                    }
                }
                .alert("Could not create the PDF", isPresented: $failed) { Button("OK") {} }
        }
        .preferredColorScheme(.dark)
    }

    static func configuration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(Dashboard(), forURLScheme: "pulse")
        return config
    }

    private func export() {
        exporting = true
        let pdfConfiguration = WKPDFConfiguration()
        webView.createPDF(configuration: pdfConfiguration) { result in
            exporting = false
            switch result {
            case .success(let data):
                let name = "Pulse " + record.endedDate.formatted(.dateTime.year().month(.abbreviated).day().hour().minute()).replacingOccurrences(of: "/", with: "-") + ".pdf"
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                do {
                    try data.write(to: url)
                    pdf = url
                } catch {
                    failed = true
                }
            case .failure:
                failed = true
            }
        }
    }
}

private struct ReportWeb: UIViewRepresentable {
    let webView: WKWebView
    let record: SessionRecord

    func makeUIView(context: Context) -> WKWebView {
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.navigationDelegate = context.coordinator
        var components = URLComponents(string: "pulse://app/report.html")!
        components.queryItems = [URLQueryItem(name: "ended", value: String(Int(record.ended)))]
        webView.load(URLRequest(url: components.url!))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    func makeCoordinator() -> Dashboard { Dashboard() }
}
