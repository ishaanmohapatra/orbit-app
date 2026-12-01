import Foundation

// MARK: - Raw data the crawler pulls off each Schoology page

struct CrawlLink: Codable, Hashable {
    var href: String
    var text: String
    var ctx: String          // text of the row / list item / card the link sits in
    var heading: String      // nearest date header above it (upcoming lists)
    var overdue: Bool        // inside an "overdue" block
    var course: String       // nearest course name around it
    var group: Bool?         // belongs to a Schoology group, not a course
    var period: String?      // grading-period label above it (grades page)
}

struct CrawlPost: Codable, Hashable {
    var id: String
    var author: String
    var course: String
    var body: String
    var time: String
    var href: String
    var group: Bool?
}

struct CrawlPage: Codable {
    var url: String
    var title: String
    var heading: String
    var loggedIn: Bool
    var links: [CrawlLink]
    var posts: [CrawlPost]
}

// MARK: - What Orbit stores

struct ScrapedItem: Equatable {
    var id: String
    var kind: ItemKind
    var title: String
    var course: String
    var due: Date?
    var isMissing: Bool
    var grade: String?
    var body: String?
    var author: String?
    var postedAt: Date?
    var url: URL?
    var period: String? = nil
}

// MARK: - Turning pages into items

enum SchoologyClassifier {
    static let base = "https://pway.schoology.com"

    private static let generic: Set<String> = ["view", "submit", "comments", "comment", "edit", "more", "details", "open",
                                               "see all", "view all", "reply", "like", "likes", "download", "preview", "x", ""]

    static func kind(for path: String) -> (ItemKind, String)? {
        let rules: [(String, ItemKind)] = [
            (#"/assignment/(\d+)"#, .assignment),
            (#"/assessment(?:_delivery)?/(\d+)"#, .test),
            (#"/course/\d+/assessments?/(\d+)"#, .test),
            (#"/discussion/(\d+)"#, .discussion),
            (#"/event/(\d+)"#, .event),
            (#"/messages/view/(\d+)"#, .message),
            (#"/(?:page|link|file|album)/(?:view/)?(\d+)"#, .material),
            (#"/course/\d+/materials/(?:gp|link|page|file)/(?:view/)?(\d+)"#, .material)
        ]
        for (pattern, k) in rules {
            if let r = path.range(of: pattern, options: .regularExpression) {
                let digits = path[r].split(separator: "/").last { $0.allSatisfy(\.isNumber) }.map(String.init) ?? ""
                if !digits.isEmpty { return (k, digits) }
            }
        }
        return nil
    }

    static func courseID(in path: String) -> String? {
        guard let r = path.range(of: #"/course/(\d+)"#, options: .regularExpression) else { return nil }
        return String(path[r].dropFirst("/course/".count))
    }

    static func cleanTitle(_ s: String) -> String {
        s.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isGeneric(_ s: String) -> Bool {
        let l = s.lowercased()
        return generic.contains(l) || l.count < 2 || l.allSatisfy { $0.isNumber || $0 == " " } || l.hasPrefix("due ")
    }

    /// Names of courses seen anywhere (links straight to /course/123 or /course/123/updates).
    static func courseNames(_ pages: [CrawlPage]) -> [String: String] {
        var names: [String: String] = [:]
        for p in pages {
            for l in p.links {
                guard let u = URL(string: l.href), let id = courseID(in: u.path) else { continue }
                let rest = u.path.replacingOccurrences(of: "/course/\(id)", with: "")
                guard rest.isEmpty || rest == "/" || rest == "/updates" || rest == "/materials" else { continue }
                let t = cleanTitle(l.text)
                if !isGeneric(t), t.count <= 120, names[id] == nil || t.count > (names[id]?.count ?? 0) { names[id] = t }
            }
            if let u = URL(string: p.url), let id = courseID(in: u.path), names[id] == nil {
                let h = cleanTitle(p.heading)
                if !h.isEmpty { names[id] = h }
            }
        }
        return names
    }

    static func classify(_ pages: [CrawlPage], now: Date = Date(), ignoreGroups: Bool = true) -> [ScrapedItem] {
        let courses = courseNames(pages)
        var items: [String: ScrapedItem] = [:]
        var order: [String] = []

        func merge(_ n: ScrapedItem) {
            if var o = items[n.id] {
                if isGeneric(o.title) || (!isGeneric(n.title) && n.title.count > o.title.count && o.title.count < 4) { o.title = n.title }
                if o.due == nil { o.due = n.due }
                o.isMissing = o.isMissing || n.isMissing
                if o.course == "Schoology" || o.course.isEmpty { o.course = n.course }
                if o.grade == nil { o.grade = n.grade }
                if (o.body ?? "").count < (n.body ?? "").count { o.body = n.body }
                if o.author == nil { o.author = n.author }
                if o.postedAt == nil { o.postedAt = n.postedAt }
                if o.period == nil { o.period = n.period }
                items[n.id] = o
            } else {
                items[n.id] = n; order.append(n.id)
            }
        }

        for page in pages {
            guard let pu = URL(string: page.url) else { continue }
            let pageCourse = courseID(in: pu.path).flatMap { courses[$0] } ?? ""
            let isGrades = pu.path.contains("/grades")
            let isOverduePage = pu.path.contains("overdue")

            for l in page.links {
                guard let u = URL(string: l.href), u.host?.hasSuffix("schoology.com") == true, let kn = kind(for: u.path) else { continue }
                if ignoreGroups && (l.group == true || u.path.contains("/group/")) { continue }
                let (k, num) = kn
                let title = cleanTitle(l.text)
                let ctx = l.ctx
                let lower = ctx.lowercased()
                var course = cleanTitle(l.course)
                if course.isEmpty || isGeneric(course) { course = pageCourse }
                if course.isEmpty, let cid = courseID(in: u.path) { course = courses[cid] ?? "" }
                if course.isEmpty { course = "Schoology" }

                var due: Date? = nil
                if k.isWork || k == .event {
                    due = SchoologyDate.parse(ctx, now: now, preferDue: true)
                        ?? SchoologyDate.parse(l.heading + " " + ctx, now: now, preferDue: false)
                }
                let missing = k.isWork && (l.overdue || isOverduePage || lower.contains("missing") || lower.contains("overdue"))
                let grade = isGrades ? SchoologyDate.grade(in: ctx) : nil
                var canonical = URLComponents(string: base)!
                canonical.path = u.path
                merge(ScrapedItem(id: "sch-\(k.rawValue)-\(num)", kind: k, title: isGeneric(title) ? firstLine(ctx) : title,
                                  course: course, due: due, isMissing: missing, grade: grade,
                                  body: k == .message ? ctx : nil, author: nil, postedAt: nil, url: canonical.url,
                                  period: (l.period?.isEmpty == false) ? l.period : nil))
            }

            let feedKind: ItemKind = pu.path.contains("/messages") ? .message : pu.path.contains("notification") ? .notification : .update
            if ignoreGroups && pu.path.contains("/group/") { continue }
            for p in page.posts {
                if ignoreGroups && p.group == true { continue }
                let body = p.body.trimmingCharacters(in: .whitespacesAndNewlines)
                guard body.count >= 3 else { continue }
                let key = p.id.isEmpty ? stableHash(p.author + "|" + String(body.prefix(120))) : p.id
                var course = cleanTitle(p.course)
                if course.isEmpty { course = pageCourse.isEmpty ? "Schoology" : pageCourse }
                let url = URL(string: p.href).flatMap { $0.scheme == "https" ? $0 : nil } ?? pu
                merge(ScrapedItem(id: "sch-\(feedKind.rawValue)-\(key)", kind: feedKind,
                                  title: firstLine(body, limit: 90), course: course, due: nil, isMissing: false, grade: nil,
                                  body: String(body.prefix(4000)), author: p.author.isEmpty ? nil : cleanTitle(p.author),
                                  postedAt: SchoologyDate.parse(p.time, now: now, preferDue: false), url: url))
            }
        }
        return order.compactMap { items[$0] }
    }

    static func firstLine(_ s: String, limit: Int = 120) -> String {
        let line = s.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? s
        return line.count > limit ? String(line.prefix(limit - 1)) + "…" : line
    }

    static func stableHash(_ s: String) -> String {
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 36)
    }
}

// MARK: - Dates as Schoology writes them

enum SchoologyDate {
    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// Understands "Due Thursday, December 4, 2026 at 11:59 pm", "Dec 4 11:59pm", "12/4/26",
    /// "Tomorrow at 3:00 pm", "Today", "2 hours ago". Without a time, due dates mean 11:59 pm.
    static func parse(_ text: String, now: Date = Date(), preferDue: Bool) -> Date? {
        var s = text.lowercased().replacingOccurrences(of: "\u{00a0}", with: " ")
        if s.isEmpty { return nil }
        if preferDue, let r = s.range(of: "due", options: .backwards) { s = String(s[r.upperBound...]) }
        let cal = Calendar.current

        if let rel = relative(s, now: now) { return rel }

        var day: Date? = nil
        if let m = s.range(of: #"\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(\d{4}))?"#, options: .regularExpression) {
            let chunk = String(s[m])
            let mon = (months.firstIndex(of: String(chunk.prefix(3))) ?? 0) + 1
            let nums = chunk.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }.compactMap(Int.init)
            if let d = nums.first {
                let year = nums.count > 1 ? nums[1] : nil
                day = make(year: year, month: mon, day: d, now: now)
            }
            s = String(s[m.upperBound...])
        } else if let m = s.range(of: #"\b(\d{1,2})/(\d{1,2})/(\d{2,4})\b"#, options: .regularExpression) {
            let p = s[m].split(separator: "/").compactMap { Int($0) }
            if p.count == 3, (1...12).contains(p[0]) {
                day = make(year: p[2] < 100 ? 2000 + p[2] : p[2], month: p[0], day: p[1], now: now)
            }
            s = String(s[m.upperBound...])
        } else if s.contains("tomorrow") {
            day = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))
        } else if s.contains("today") {
            day = cal.startOfDay(for: now)
        } else if s.contains("yesterday") {
            day = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now))
        }
        guard let d = day else { return nil }

        if let t = s.range(of: #"(\d{1,2})(?::(\d{2}))?\s*(am|pm)"#, options: .regularExpression) {
            let chunk = String(s[t])
            let nums = chunk.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }.compactMap(Int.init)
            var h = nums.first ?? 23
            let mi = nums.count > 1 ? nums[1] : 0
            if chunk.hasSuffix("pm"), h < 12 { h += 12 }
            if chunk.hasSuffix("am"), h == 12 { h = 0 }
            return cal.date(bySettingHour: min(h, 23), minute: min(mi, 59), second: 0, of: d)
        }
        return cal.date(bySettingHour: 23, minute: 59, second: 0, of: d)
    }

    private static func relative(_ s: String, now: Date) -> Date? {
        guard let r = s.range(of: #"(\d+|an?|one)\s+(second|minute|min|hour|hr|day|week)s?\s+ago"#, options: .regularExpression) else { return nil }
        let chunk = String(s[r])
        let n = Int(chunk.components(separatedBy: " ").first ?? "") ?? 1
        let unit: Double = chunk.contains("week") ? 604800 : chunk.contains("day") ? 86400 : (chunk.contains("hour") || chunk.contains("hr")) ? 3600 : chunk.contains("min") ? 60 : 1
        return now.addingTimeInterval(-Double(n) * unit)
    }

    private static func make(year: Int?, month: Int, day: Int, now: Date) -> Date? {
        let cal = Calendar.current
        guard (1...31).contains(day) else { return nil }
        if let y = year { return cal.date(from: DateComponents(year: y, month: month, day: day)) }
        let y = cal.component(.year, from: now)
        return [y - 1, y, y + 1].compactMap { cal.date(from: DateComponents(year: $0, month: month, day: day)) }
            .min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
    }

    /// "18/20", "18 / 20", "8.5/10" — but not dates like 12/4/26.
    static func grade(in text: String) -> String? {
        guard let r = text.range(of: #"(?<![\d/.])(\d{1,4}(?:\.\d+)?)\s*/\s*(\d{1,4}(?:\.\d+)?)(?![\d/])"#, options: .regularExpression) else { return nil }
        return String(text[r]).replacingOccurrences(of: " ", with: "")
    }
}
