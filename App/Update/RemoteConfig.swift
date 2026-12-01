import Foundation

/// Settings Orbit downloads on every sync, so scraping rules, the marking-period cutoff
/// and even the page reader can be fixed without reinstalling the app.
struct RemoteConfig: Codable, Equatable {
    var configVersion: Int = 1
    /// Anything due before this day (yyyy-MM-dd, local time) is ignored. MP1 ended 11/11.
    var cutoffDate: String = "2026-11-12"
    /// Grading-period labels whose assignments are ignored.
    var ignorePeriods: [String] = ["MP1", "MP 1", "Q1", "Marking Period 1", "Quarter 1", "1st Quarter", "First Quarter"]
    /// Skip Schoology groups (clubs, school-wide groups); keep only courses.
    var ignoreGroups: Bool = true
    /// Case-insensitive substrings; matching titles are hidden.
    var ignoreTitlePatterns: [String] = []
    /// Extra Schoology paths to read on every sync, e.g. "/home/course-dashboard".
    var extraPages: [String] = []
    var maxCourses: Int = 16
    var nagHoursDefault: Int = 2
    /// Shown as a banner when not empty.
    var announcement: String = ""
    /// Extra instructions for the AI assistant.
    var aiSystemPrompt: String = ""
    /// When set, replaces the built-in page reader (must return the same JSON shape).
    var extractorJS: String = ""

    static let remoteURL = URL(string: "https://raw.githubusercontent.com/ishaanmohapatra/orbit-app/main/config/orbit-config.json")!

    var cutoff: Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = .current
        return f.date(from: cutoffDate) ?? f.date(from: "2026-11-12")!
    }

    func isIgnoredPeriod(_ text: String) -> Bool {
        let t = " " + text.lowercased().replacingOccurrences(of: "\n", with: " ") + " "
        return ignorePeriods.contains { p in
            let needle = p.lowercased()
            guard let r = t.range(of: needle) else { return false }
            // "MP1" must not match "MP10"/"MP12"
            let after = t[r.upperBound...].first
            return !(after?.isNumber ?? false)
        }
    }

    func isIgnoredTitle(_ title: String) -> Bool {
        let l = title.lowercased()
        return ignoreTitlePatterns.contains { !$0.isEmpty && l.contains($0.lowercased()) }
    }

    // MARK: cache + fetch

    private static let key = "remoteConfig"
    private static var store: UserDefaults { UserDefaults(suiteName: OrbitSnapshot.appGroup) ?? .standard }

    static var current: RemoteConfig {
        if let d = store.data(forKey: key), let c = try? JSONDecoder().decode(RemoteConfig.self, from: d) { return c }
        return RemoteConfig()
    }

    /// Downloads the latest config; keeps the cached one when offline.
    @discardableResult
    static func refresh() async -> RemoteConfig {
        var req = URLRequest(url: remoteURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        if let result = try? await URLSession.shared.data(for: req),
           (result.1 as? HTTPURLResponse)?.statusCode == 200,
           let c = try? JSONDecoder().decode(RemoteConfig.self, from: result.0) {
            store.set(result.0, forKey: key)
            return c
        }
        return current
    }
}

extension RemoteConfig {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = RemoteConfig()
        configVersion = try c.decodeIfPresent(Int.self, forKey: .configVersion) ?? d.configVersion
        cutoffDate = try c.decodeIfPresent(String.self, forKey: .cutoffDate) ?? d.cutoffDate
        ignorePeriods = try c.decodeIfPresent([String].self, forKey: .ignorePeriods) ?? d.ignorePeriods
        ignoreGroups = try c.decodeIfPresent(Bool.self, forKey: .ignoreGroups) ?? d.ignoreGroups
        ignoreTitlePatterns = try c.decodeIfPresent([String].self, forKey: .ignoreTitlePatterns) ?? d.ignoreTitlePatterns
        extraPages = try c.decodeIfPresent([String].self, forKey: .extraPages) ?? d.extraPages
        maxCourses = try c.decodeIfPresent(Int.self, forKey: .maxCourses) ?? d.maxCourses
        nagHoursDefault = try c.decodeIfPresent(Int.self, forKey: .nagHoursDefault) ?? d.nagHoursDefault
        announcement = try c.decodeIfPresent(String.self, forKey: .announcement) ?? d.announcement
        aiSystemPrompt = try c.decodeIfPresent(String.self, forKey: .aiSystemPrompt) ?? d.aiSystemPrompt
        extractorJS = try c.decodeIfPresent(String.self, forKey: .extractorJS) ?? d.extractorJS
    }
}
