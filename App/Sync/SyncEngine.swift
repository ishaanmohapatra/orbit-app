import Foundation
import SwiftData
import WidgetKit

/// Runs a sync: reads all of Schoology, then Genesis and the optional calendar feed.
/// Merges everything into the store, announces anything new and refreshes every reminder.
@MainActor
final class SyncEngine: ObservableObject {
    static let shared = SyncEngine()

    @Published var isSyncing = false
    @Published var status = ""
    @Published var lastError: String?

    let defaults = UserDefaults(suiteName: OrbitSnapshot.appGroup) ?? .standard
    static let feedKey = "schoologyFeedURL"
    static let lastSyncKey = "lastSync"
    static let schoologyStatusKey = "schoologyStatus"
    static let genesisStatusKey = "genesisStatus"
    static let lastCountKey = "lastCrawlCount"

    var context: ModelContext { Persistence.shared.mainContext }

    var lastSync: Date? { defaults.object(forKey: Self.lastSyncKey) as? Date }

    // MARK: - Run

    /// `light` is used for background refresh: fewer pages so it fits in iOS's time budget.
    @discardableResult
    func syncAll(light: Bool = false) async -> Int {
        guard !isSyncing else { return 0 }
        isSyncing = true
        defer { isSyncing = false; status = "" }
        var changed = 0
        lastError = nil
        status = "Checking for updates…"
        let cfg = await RemoteConfig.refresh()
        purgeIgnored(cfg)
        Task { await UpdateChecker.shared.check() }

        // 1. Schoology, the whole account
        do {
            SchoologyCrawler.shared.progress = { [weak self] s in self?.status = s }
            let pages = try await SchoologyCrawler.shared.crawl(maxCourses: light ? 6 : cfg.maxCourses, includeMaterials: !light)
            let items = SchoologyClassifier.classify(pages, ignoreGroups: cfg.ignoreGroups).filter { Self.keep($0, cfg) }
            changed += importSchoology(items, fullPass: !light)
            defaults.set("ok", forKey: Self.schoologyStatusKey)
            defaults.set(items.count, forKey: Self.lastCountKey)
        } catch SchoologyCrawler.CrawlError.notSignedIn {
            defaults.set("signed out", forKey: Self.schoologyStatusKey)
            lastError = "Signed out of Schoology. Tap to sign in again."
        } catch {
            defaults.set("error", forKey: Self.schoologyStatusKey)
            lastError = "Couldn't read Schoology: \(error.localizedDescription)"
        }

        // 2. Genesis (works while its sign-in is still valid)
        if !light, defaults.bool(forKey: "genesisConnected") {
            status = "Reading Genesis…"
            if let rows = try? await SchoologyCrawler.shared.genesisRows() {
                importGenesis(rows: rows, pageURL: GenesisBrowser.assignments)
            } else {
                defaults.set("sign in again", forKey: Self.genesisStatusKey)
            }
        }

        // 3. Optional calendar feed backup
        if let url = Self.normalizedFeedURL(feedURLString),
           let result = try? await URLSession.shared.data(from: url),
           (result.1 as? HTTPURLResponse)?.statusCode == 200,
           let text = String(data: result.0, encoding: .utf8) {
            changed += importFeed(ICSParser.parse(text))
        }

        defaults.set(Date(), forKey: Self.lastSyncKey)
        await afterChange()
        return changed
    }

    // MARK: - Schoology

    func importSchoology(_ items: [ScrapedItem], fullPass: Bool) -> Int {
        let existing = (try? context.fetch(FetchDescriptor<Assignment>())) ?? []
        var byID = Dictionary(existing.map { ($0.externalID, $0) }, uniquingKeysWith: { a, _ in a })
        let firstEver = !existing.contains { $0.source == .schoology }
        var fresh: [ScrapedItem] = []
        var changed = 0
        let now = Date()

        for s in items {
            if let a = byID[s.id] {
                var touched = false
                if !s.title.isEmpty, a.title != s.title, !SchoologyClassifier.isGeneric(s.title) { a.title = s.title; touched = true }
                if let d = s.due, a.due != d { a.due = d; touched = true }
                if s.course != "Schoology", a.course != s.course { a.course = s.course; touched = true }
                if s.isMissing && !a.isMissing { a.isMissing = true; touched = true; fresh.append(s) }   // newly missing = alert
                if let g = s.grade, a.grade != g { a.grade = g; touched = true }
                if let b = s.body, (a.body ?? "").count < b.count { a.body = b; touched = true }
                if a.author == nil, let au = s.author { a.author = au }
                if a.postedAt == nil, let p = s.postedAt { a.postedAt = p }
                a.lastSeenAt = now
                if touched { a.updatedAt = now; changed += 1 }
            } else {
                let a = Assignment(externalID: s.id, title: s.title, course: s.course, due: s.due,
                                   source: .schoology, kind: s.kind, url: s.url, isMissing: s.isMissing)
                a.grade = s.grade; a.body = s.body; a.author = s.author; a.postedAt = s.postedAt
                a.isRead = firstEver   // don't flood the Updates list with "unread" on the first import
                context.insert(a); byID[s.id] = a
                changed += 1
                fresh.append(s)
            }
        }

        // On a full pass, work Schoology no longer lists as missing has been handed in or excused.
        if fullPass {
            let missingNow = Set(items.filter(\.isMissing).map(\.id))
            for a in existing where a.source == .schoology && a.isMissing && !missingNow.contains(a.externalID) {
                a.isMissing = false; a.updatedAt = now; changed += 1
            }
        }
        try? context.save()

        if firstEver {
            if !items.isEmpty { NotificationScheduler.shared.announceImport(count: items.count, missing: items.filter(\.isMissing).count) }
        } else if !fresh.isEmpty {
            NotificationScheduler.shared.announceNew(fresh)
        }
        return changed
    }

    // MARK: - Marking-period cutoff, groups, ignore rules

    static func keep(_ s: ScrapedItem, _ cfg: RemoteConfig) -> Bool {
        if cfg.isIgnoredTitle(s.title) { return false }
        if let p = s.period, cfg.isIgnoredPeriod(p) { return false }
        if s.kind.isWork || s.kind == .event, let d = s.due, d < cfg.cutoff { return false }
        if s.kind.isFeed, let p = s.postedAt, p < cfg.cutoff { return false }
        return true
    }

    /// Removes stored items that the current rules ignore (MP1 work, old posts).
    func purgeIgnored(_ cfg: RemoteConfig) {
        let all = (try? context.fetch(FetchDescriptor<Assignment>())) ?? []
        var removed = 0
        for a in all where a.source != .manual {
            let oldWork = (a.isWork || a.kind == .event) && (a.due.map { $0 < cfg.cutoff } ?? false)
            let oldFeed = a.kind.isFeed && (a.postedAt.map { $0 < cfg.cutoff } ?? false)
            if oldWork || oldFeed || cfg.isIgnoredTitle(a.title) { context.delete(a); removed += 1 }
        }
        if removed > 0 { try? context.save() }
    }

    // MARK: - Calendar feed (optional backup)

    var feedURLString: String {
        get { defaults.string(forKey: Self.feedKey) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.feedKey) }
    }

    static func normalizedFeedURL(_ s: String) -> URL? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().hasPrefix("webcal://") { t = "https://" + t.dropFirst("webcal://".count) }
        if t.lowercased().hasPrefix("http://") { t = "https://" + t.dropFirst("http://".count) }
        guard let u = URL(string: t), u.scheme == "https", let host = u.host, host.hasSuffix("schoology.com") else { return nil }
        return u
    }

    func importFeed(_ events: [ICSEvent]) -> Int {
        let existing = (try? context.fetch(FetchDescriptor<Assignment>())) ?? []
        var changed = 0
        let horizon = Date().addingTimeInterval(-14 * 86400)
        for e in events {
            guard let start = e.start, start > horizon, start >= RemoteConfig.current.cutoff else { continue }
            // Prefer the crawler's record when the feed points at the same Schoology page.
            if let u = e.url, let kn = SchoologyClassifier.kind(for: u.path) {
                let (k, num) = kn
                let id = "sch-\(k.rawValue)-\(num)"
                if let a = existing.first(where: { $0.externalID == id }) {
                    if a.due == nil { a.due = start; changed += 1 }
                    continue
                }
                let a = Assignment(externalID: id, title: e.summary, course: "Schoology", due: start, source: .schoology, kind: k, url: u)
                context.insert(a); changed += 1
                continue
            }
            let id = "ics-" + e.uid
            if let a = existing.first(where: { $0.externalID == id }) {
                if a.due != start { a.due = start; changed += 1 }
            } else {
                context.insert(Assignment(externalID: id, title: e.summary, course: "Schoology", due: start, source: .schoology, kind: .event, url: e.url))
                changed += 1
            }
        }
        try? context.save()
        return changed
    }

    // MARK: - Genesis

    @discardableResult
    func importGenesis(rows: [[String]], pageURL: URL?) -> (missing: Int, upcoming: Int) {
        let parsed = GenesisParser.parse(rows: rows)
        let existing = (try? context.fetch(FetchDescriptor<Assignment>())) ?? []
        var byID = Dictionary(existing.map { ($0.externalID, $0) }, uniquingKeysWith: { a, _ in a })
        var missing = 0, upcoming = 0
        var newlyMissing: [ScrapedItem] = []
        let today = Calendar.current.startOfDay(for: Date())
        let cfg = RemoteConfig.current
        for g in parsed {
            if let p = g.period, cfg.isIgnoredPeriod(p) { continue }
            if let d = g.due, d < cfg.cutoff { continue }
            if cfg.isIgnoredTitle(g.title) { continue }
            guard g.isMissing || (g.due ?? .distantPast) >= today else { continue }
            if let twin = existing.first(where: { $0.source == .schoology && $0.kind.isWork && Self.similar($0.title, g.title) }) {
                if g.isMissing && !twin.isMissing { twin.isMissing = true; twin.updatedAt = Date() }
                if g.isMissing { missing += 1 }
                continue
            }
            let id = "gen-" + Self.slug(g.course) + "-" + Self.slug(g.title)
            if let a = byID[id] {
                if g.isMissing && !a.isMissing {
                    newlyMissing.append(ScrapedItem(id: id, kind: .assignment, title: g.title, course: g.course, due: g.due, isMissing: true, grade: nil, body: nil, author: nil, postedAt: nil, url: pageURL))
                }
                a.isMissing = g.isMissing; a.due = g.due ?? a.due; a.lastSeenAt = Date(); a.updatedAt = Date()
            } else {
                let a = Assignment(externalID: id, title: g.title, course: g.course, due: g.due, source: .genesis,
                                   kind: .assignment, url: pageURL, points: g.points, isMissing: g.isMissing)
                context.insert(a); byID[id] = a
                if g.isMissing {
                    newlyMissing.append(ScrapedItem(id: id, kind: .assignment, title: g.title, course: g.course, due: g.due, isMissing: true, grade: nil, body: nil, author: nil, postedAt: nil, url: pageURL))
                }
            }
            if g.isMissing { missing += 1 } else { upcoming += 1 }
        }
        let missingIDs = Set(parsed.filter(\.isMissing).map { "gen-" + Self.slug($0.course) + "-" + Self.slug($0.title) })
        if !parsed.isEmpty {
            for a in existing where a.source == .genesis && a.isMissing && !missingIDs.contains(a.externalID) { a.isMissing = false }
        }
        try? context.save()
        defaults.set(parsed.isEmpty ? "no rows found" : "ok", forKey: Self.genesisStatusKey)
        if !parsed.isEmpty { defaults.set(true, forKey: "genesisConnected") }
        if !newlyMissing.isEmpty { NotificationScheduler.shared.announceNew(newlyMissing) }
        Task { await afterChange() }
        return (missing, upcoming)
    }

    static func slug(_ s: String) -> String {
        let mapped = s.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" }
        return String(String(mapped).split(separator: "-").joined(separator: "-").prefix(60))
    }

    static func similar(_ a: String, _ b: String) -> Bool {
        let x = slug(a), y = slug(b)
        return !x.isEmpty && !y.isEmpty && (x == y || x.contains(y) || y.contains(x))
    }

    // MARK: - After every change

    func afterChange() async {
        let all = (try? context.fetch(FetchDescriptor<Assignment>())) ?? []
        let open = all.filter { !$0.isDone && ($0.isWork || $0.kind == .event) }
        let snap = OrbitSnapshot(generatedAt: Date(), items: open.map {
            .init(id: $0.externalID, title: $0.title, course: $0.course, due: $0.due,
                  isMissing: $0.isMissing, source: $0.sourceRaw, kind: $0.kindRaw)
        })
        snap.save()
        WidgetCenter.shared.reloadAllTimelines()
        await NotificationScheduler.shared.reschedule(using: snap)
        #if os(iOS)
        await LiveActivityManager.shared.update(using: snap)
        #endif
    }
}
