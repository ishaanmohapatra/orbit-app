import SwiftUI
import WebKit

/// You sign in to pway.schoology.com yourself, on Schoology's own page. Orbit never sees
/// or stores the password; it only keeps the session cookie, like Safari would.
/// When the Schoology home page loads, Orbit closes this sheet and reads the account.
@MainActor
final class SchoologySignIn: NSObject, ObservableObject, WKNavigationDelegate {
    static let loginURL = URL(string: "https://pway.schoology.com/login")!
    let webView: WKWebView
    @Published var signedIn = false
    @Published var isLoading = false

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.load(URLRequest(url: Self.loginURL))
    }

    nonisolated func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        Task { @MainActor in self.isLoading = true }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.isLoading = false
            guard let u = webView.url, u.host?.hasSuffix("schoology.com") == true else { return }
            let p = u.path
            if !p.hasPrefix("/login") && (p.hasPrefix("/home") || p.hasPrefix("/course") || p.hasPrefix("/grades") || p == "/") {
                let hasPassword = (try? await webView.evaluateJavaScript("!!document.querySelector('input[type=password]')")) as? Bool ?? false
                if !hasPassword { self.signedIn = true }
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.isLoading = false }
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
                WebViewHost(webView: model.webView)
            }
            .navigationTitle("Schoology")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { if model.isLoading { ProgressView().controlSize(.small) } }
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
