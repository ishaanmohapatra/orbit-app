import Foundation
import SwiftUI

/// Checks GitHub Releases for a newer Orbit build. Installing uses SideStore or AltStore,
/// which re-sign and install the new version on the phone with no computer involved.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    static let repo = "ishaanmohapatra/orbit-app"
    static let versionURL = URL(string: "https://github.com/\(repo)/releases/latest/download/version.json")!
    static let sourceURL = "https://github.com/\(repo)/releases/latest/download/source.json"
    static let latestIPA = "https://github.com/\(repo)/releases/latest/download/Orbit.ipa"

    struct Release: Codable, Equatable {
        var version: String
        var build: Int
        var date: String
        var notes: String
        var ipa: String
    }

    @Published var available: Release?
    @Published var lastChecked: Date?
    @Published var checking = false
    @Published var error: String?

    var currentBuild: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0 }
    var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }

    func check() async {
        guard !checking else { return }
        checking = true; defer { checking = false }
        var req = URLRequest(url: Self.versionURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.fileDoesNotExist) }
            let r = try JSONDecoder().decode(Release.self, from: data)
            available = r.build > currentBuild ? r : nil
            error = nil
        } catch {
            self.error = "Couldn't reach the update server."
        }
        lastChecked = Date()
    }

    private func encoded(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s
    }

    /// One-tap install links. SideStore first (works without a computer), AltStore second.
    var sideStoreInstall: URL? { URL(string: "sidestore://install?url=\(encoded(available?.ipa ?? Self.latestIPA))") }
    var altStoreInstall: URL? { URL(string: "altstore://install?url=\(encoded(available?.ipa ?? Self.latestIPA))") }
    var sideStoreAddSource: URL? { URL(string: "sidestore://source?url=\(encoded(Self.sourceURL))") }
    var altStoreAddSource: URL? { URL(string: "altstore://source?url=\(encoded(Self.sourceURL))") }
    var directDownload: URL { URL(string: available?.ipa ?? Self.latestIPA)! }
}

/// Banner shown on Today when a new build is out.
struct UpdateBanner: View {
    @ObservedObject var updater = UpdateChecker.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let r = updater.available {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill").font(.title2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Orbit \(r.version) (\(r.build)) is ready").font(.headline)
                        if !r.notes.isEmpty { Text(r.notes).font(.caption).lineLimit(3).opacity(0.85) }
                    }
                }
                HStack {
                    Button("Update with SideStore") { if let u = updater.sideStoreInstall { openURL(u) } }
                        .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                    Menu("Other ways") {
                        Button("Update with AltStore") { if let u = updater.altStoreInstall { openURL(u) } }
                        Button("Download the IPA") { openURL(updater.directDownload) }
                    }
                    .foregroundStyle(.white)
                }
            }
            .foregroundStyle(.white)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(LinearGradient(colors: [Color(red: 0.18, green: 0.42, blue: 1), Color(red: 0.45, green: 0.25, blue: 0.95)], startPoint: .topLeading, endPoint: .bottomTrailing)))
        }
    }
}
