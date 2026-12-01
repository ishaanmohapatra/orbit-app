import SwiftUI
import WebKit

/// You sign in to pway.schoology.com yourself, on Schoology's own page. Orbit never sees
/// or stores the password; it only keeps the session cookie, like Safari would.
/// When the Schoology home page loads, Orbit closes this sheet and reads the account.
@MainActor
final class SchoologySignIn: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    /// /home bounces to Piscataway's own sign-in form (with the district's school id),
    /// which is more reliable than the generic /login page.
    static let startURL = URL(string: "https://pway.schoology.com/home")!
    static let desktopAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    let webView: WKWebView
    @Published var signedIn = false
    @Published var isLoading = false
    @Published var errorText: String?
    @Published var host = "pway.schoology.com"

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 700), configuration: config)
        webView.customUserAgent = Self.desktopAgent      // avoids Schoology's "get the app" redirect on iPhone
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        reload()
    }

    func reload() {
        errorText = nil
        webView.load(URLRequest(url: Self.startURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
    }

    // Keep single sign-on pop-ups (Google, ClassLink) inside the same view.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                             for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }

    // Only web pages load here; app links (schoology://, itms-apps://) are ignored instead of blanking the page.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                             decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        let scheme = navigationAction.request.url?.scheme?.lowercased() ?? "https"
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url, scheme.hasPrefix("http") {
            webView.load(URLRequest(url: url)); decisionHandler(.cancel); return
        }
        decisionHandler(scheme == "http" || scheme == "https" || scheme == "about" || scheme == "blob" || scheme == "data" ? .allow : .cancel)
    }

    nonisolated func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        Task { @MainActor in self.isLoading = true; self.errorText = nil }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.isLoading = false
            guard let u = webView.url else { return }
            self.host = u.host ?? ""
            guard u.host?.hasSuffix("schoology.com") == true else { return }
            let p = u.path
            if !p.hasPrefix("/login") && (p.hasPrefix("/home") || p.hasPrefix("/course") || p.hasPrefix("/grades") || p == "/" || p.isEmpty) {
                let hasPassword = (try? await webView.evaluateJavaScript("!!document.querySelector('input[type=password]')")) as? Bool ?? false
                if !hasPassword { self.signedIn = true }
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.show(error) }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.show(error) }
    }

    nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Task { @MainActor in self.reload() }
    }

    private func show(_ error: Error) {
        isLoading = false
        let ns = error as NSError
        if ns.code == NSURLErrorCancelled || ns.code == 102 { return }   // redirects and ignored app links
        errorText = "Couldn't load Schoology: \(error.localizedDescription)"
    }

    /// Clears Schoology cookies (sign out).
    static func signOut() async {
        let store = WKWebsiteDataStore.default()
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        let mine = records.filter { $0.displayName.contains("schoology") }
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: mine)
    }
}

struct SchoologySignInView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var sync: SyncEngine
    @StateObject private var model = SchoologySignIn()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("Sign in with your Piscataway Schoology account. Orbit reads your assignments, updates and grades after you sign in.")
                    .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(12)
                if let e = model.errorText {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(e).font(.callout)
                        HStack {
                            Button("Try again") { model.reload() }.buttonStyle(.borderedProminent).tint(Orbit.signal)
                            Link("Open in Safari", destination: SchoologySignIn.startURL)
                        }
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Orbit.late.opacity(0.1))
                }
                WebViewHost(webView: model.webView)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle("Schoology")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    if model.isLoading { ProgressView().controlSize(.small) }
                    else { Button { model.reload() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Reload") }
                }
            }
            .onChange(of: model.signedIn) { _, ok in
                guard ok else { return }
                sync.defaults.set("ok", forKey: SyncEngine.schoologyStatusKey)
                dismiss()
                Task { await sync.syncAll() }
            }
        }
        #if os(macOS)
        .frame(minWidth: 820, minHeight: 680)
        #endif
    }
}
