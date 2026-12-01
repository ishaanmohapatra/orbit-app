import SwiftUI
import WebKit

/// You sign in to the Genesis Parent Portal yourself inside this built-in browser
/// (Orbit never sees or stores your password). Once you're on the gradebook
/// "Assignments" page, Orbit reads the table and imports missing and upcoming work.
/// The sign-in cookie is kept, so later imports are one tap.
@MainActor
final class GenesisBrowser: NSObject, ObservableObject, WKNavigationDelegate {
    static let home = URL(string: "https://parents.pway.org")!
    static let assignments = URL(string: "https://parents.pway.org/piscataway/parents?tab1=studentdata&tab2=gradebook&tab3=listassignments&action=form")!

    let webView: WKWebView
    @Published var currentURL: URL?
    @Published var isLoading = false
    @Published var result: String?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 700), configuration: config)
        webView.customUserAgent = SchoologySignIn.desktopAgent
        super.init()
        webView.navigationDelegate = self
        webView.load(URLRequest(url: Self.home))
    }

    var onAssignmentsPage: Bool { currentURL?.absoluteString.lowercased().contains("listassignments") ?? false }

    func goToAssignments() { webView.load(URLRequest(url: Self.assignments)) }

    static let rowsScript = """
    JSON.stringify(Array.from(document.querySelectorAll('tr')).map(function(tr){
      return Array.from(tr.children).map(function(td){ return (td.innerText || '').trim(); });
    }).filter(function(r){ return r.length >= 3; }))
    """

    func importPage() {
        webView.evaluateJavaScript(Self.rowsScript) { [weak self] value, _ in
            Task { @MainActor in
                guard let self else { return }
                guard let s = value as? String, let data = s.data(using: .utf8),
                      let rows = try? JSONDecoder().decode([[String]].self, from: data) else {
                    self.result = "Couldn't read this page. Open Gradebook › Assignments and try again."
                    return
                }
                let r = SyncEngine.shared.importGenesis(rows: rows, pageURL: self.currentURL)
                self.result = r.missing + r.upcoming == 0
                    ? "No assignments found on this page. Choose Gradebook › Assignments (all marking periods) and import again."
                    : "Imported \(r.missing) missing and \(r.upcoming) upcoming assignments."
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        Task { @MainActor in self.isLoading = true }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.isLoading = false
            self.currentURL = webView.url
            if self.onAssignmentsPage { self.importPage() }   // auto-import when you land on Assignments
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.isLoading = false }
    }
}

#if os(iOS)
struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
#else
struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
#endif

struct GenesisBrowserView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var browser = GenesisBrowser()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let r = browser.result {
                    Text(r).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12).background(Orbit.signal.opacity(0.1))
                }
                WebViewHost(webView: browser.webView)
            }
            .navigationTitle("Genesis")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    if browser.isLoading { ProgressView().controlSize(.small) }
                    Button("Assignments") { browser.goToAssignments() }
                    Button("Import page") { browser.importPage() }.bold()
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 900, minHeight: 680)
        #endif
    }
}
