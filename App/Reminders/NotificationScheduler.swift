import Foundation
import UserNotifications
import SwiftData

/// Reminders in four layers:
/// 1. **Escalation** for every deadline: 1 day, 3 h, 1 h and 15 min before.
/// 2. **Missing nag**: while anything is missing, a reminder every N hours during waking hours,
///    plus a nightly 8 pm check that repeats even if the app isn't opened.
/// 3. **New-item alerts**: new assignments, tests, updates, messages, or anything newly marked missing.
/// 4. **Morning briefing** at 7 am.
/// Every alert has Mark done / Snooze 1 hour / Open buttons, so it can be handled from the Lock Screen or Watch.
@MainActor
final class NotificationScheduler: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationScheduler()
    private let center = UNUserNotificationCenter.current()
    private let prefix = "orbit."

    static let category = "ORBIT_DUE"
    static let doneAction = "ORBIT_DONE"
    static let snoozeAction = "ORBIT_SNOOZE"

    private var defaults: UserDefaults { UserDefaults(suiteName: OrbitSnapshot.appGroup) ?? .standard }

    /// Hours between missing-work nags (0 turns them off). Default every 2 hours.
    var nagHours: Int {
        get { defaults.object(forKey: "nagHours") as? Int ?? 2 }
        set { defaults.set(newValue, forKey: "nagHours") }
    }
    var quietStart: Int { defaults.object(forKey: "quietStart") as? Int ?? 22 }
    var quietEnd: Int { defaults.object(forKey: "quietEnd") as? Int ?? 7 }
    var announceUpdates: Bool {
        get { defaults.object(forKey: "announceUpdates") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "announceUpdates") }
    }

    static let nudges = [
        "Knock one out now; it'll take less time than you think.",
        "20 focused minutes clears most of these. You've got this.",
        "Late beats never. Turn one in and feel the weight lift.",
        "Start with the smallest one. Momentum does the rest.",
        "Future you is cheering. Open Orbit and pick one.",
        "One down = XP + a streak. Let's go."
    ]

    private let stages: [(seconds: TimeInterval, tag: String)] = [
        (24 * 3600, "1d"), (3 * 3600, "3h"), (3600, "1h"), (15 * 60, "15m")
    ]

    func configure() {
        center.delegate = self
        let done = UNNotificationAction(identifier: Self.doneAction, title: "Mark done", options: [])
        let snooze = UNNotificationAction(identifier: Self.snoozeAction, title: "Snooze 1 hour", options: [])
        let open = UNNotificationAction(identifier: "ORBIT_OPEN", title: "Open", options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.category, actions: [done, snooze, open], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "ORBIT_INFO", actions: [open], intentIdentifiers: [], options: [])
        ])
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    // MARK: - Schedule everything

    func reschedule(using snap: OrbitSnapshot) async {
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) })

        let now = Date()
        let snoozes = snoozeMap()
        var requests: [(Date, UNNotificationRequest)] = []

        // 1. Escalation per deadline
        for item in snap.upcoming where item.kind != "event" || item.due.map({ $0.timeIntervalSince(now) < 86400 * 2 }) == true {
            guard let due = item.due else { continue }
            for stage in stages {
                var fire = due.addingTimeInterval(-stage.seconds)
                if let s = snoozes[item.id], s > fire { fire = s }
                guard fire > now.addingTimeInterval(5), fire < due else { continue }
                let c = content(title: item.title, subtitle: item.course, body: message(for: stage.tag, item: item, due: due), id: item.id)
                c.interruptionLevel = stage.seconds <= 3600 ? .timeSensitive : .active
                c.relevanceScore = 1 - min(stage.seconds / 86400, 1)
                requests.append((fire, request("\(prefix)\(item.id).\(stage.tag)", c, at: fire)))
            }
        }

        // 2. Missing nag
        let missing = snap.late
        if !missing.isEmpty && nagHours > 0 {
            let names = missing.prefix(3).map(\.title).joined(separator: ", ")
            let more = missing.count > 3 ? " and \(missing.count - 3) more" : ""
            var t = nextWakingSlot(after: now.addingTimeInterval(20 * 60))
            var n = 0
            while n < 14, t < now.addingTimeInterval(48 * 3600) {
                if snoozes["nag"].map({ $0 > t }) != true {
                    let c = content(title: missing.count == 1 ? "1 missing assignment" : "\(missing.count) missing assignments",
                                    subtitle: "", body: "Still open: \(names)\(more). " + Self.nudges[n % Self.nudges.count], id: missing[0].id)
                    c.interruptionLevel = .timeSensitive
                    c.threadIdentifier = "missing"
                    requests.append((t, request("\(prefix)nag.\(n)", c, at: t)))
                }
                n += 1
                t = nextWakingSlot(after: t.addingTimeInterval(TimeInterval(nagHours) * 3600))
            }
            // Nightly check that keeps repeating even if Orbit isn't opened for days.
            let c = content(title: "Missing work check", subtitle: "",
                            body: "You had \(missing.count) missing in Orbit at the last sync. Open Orbit to refresh and clear them.", id: missing[0].id)
            var comps = DateComponents(); comps.hour = 20; comps.minute = 0
            try? await center.add(UNNotificationRequest(identifier: "\(prefix)nightly", content: c,
                                                        trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)))
        }

        // iOS keeps at most 64 pending: keep the soonest.
        for (_, r) in requests.sorted(by: { $0.0 < $1.0 }).prefix(56) { try? await center.add(r) }
        await scheduleDigest(snap)
        try? await center.setBadgeCount(snap.late.count + snap.dueWithin(86400))
    }

    private func content(title: String, subtitle: String, body: String, id: String) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = title
        if !subtitle.isEmpty { c.subtitle = subtitle }
        c.body = body
        c.sound = .default
        c.categoryIdentifier = Self.category
        c.threadIdentifier = subtitle.isEmpty ? "orbit" : subtitle
        c.userInfo = ["id": id]
        return c
    }

    private func request(_ id: String, _ c: UNNotificationContent, at date: Date) -> UNNotificationRequest {
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
    }

    /// The first moment at or after `date` outside quiet hours.
    private func nextWakingSlot(after date: Date) -> Date {
        let cal = Calendar.current
        let h = cal.component(.hour, from: date)
        let quiet = quietStart > quietEnd ? (h >= quietStart || h < quietEnd) : (h >= quietStart && h < quietEnd)
        guard quiet else { return date }
        var morning = cal.date(bySettingHour: quietEnd, minute: 5, second: 0, of: date) ?? date
        if morning <= date { morning = cal.date(byAdding: .day, value: 1, to: morning) ?? morning }
        return morning
    }

    private func message(for tag: String, item: OrbitSnapshot.Item, due: Date) -> String {
        let time = due.formatted(date: .omitted, time: .shortened)
        let what = item.kind == "test" ? "Test" : item.kind == "event" ? "Event" : "Due"
        switch tag {
        case "1d": return "\(what) tomorrow at \(time). A first pass tonight makes tomorrow easy."
        case "3h": return "\(what) in 3 hours (\(time)). Good moment to start."
        case "1h": return "One hour left. Wrap it up and submit."
        default: return "Final call: \(what.lowercased()) at \(time)."
        }
    }

    private func scheduleDigest(_ snap: OrbitSnapshot) async {
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day], from: Date())
        comps.hour = 7; comps.minute = 0
        var fire = cal.date(from: comps) ?? Date()
        if fire <= Date() { fire = cal.date(byAdding: .day, value: 1, to: fire) ?? fire }
        let dayEnd = fire.addingTimeInterval(17 * 3600)
        let today = snap.upcoming.filter { ($0.due ?? .distantFuture) <= dayEnd }
        let late = snap.late
        guard !today.isEmpty || !late.isEmpty else { return }
        var parts: [String] = []
        if !today.isEmpty { parts.append("\(today.count) due today: " + today.prefix(3).map(\.title).joined(separator: ", ")) }
        if !late.isEmpty { parts.append("\(late.count) missing") }
        let c = content(title: "Today in Orbit", subtitle: "", body: parts.joined(separator: ". ") + ".", id: (late.first ?? today.first)?.id ?? "")
        c.categoryIdentifier = "ORBIT_INFO"
        try? await center.add(request("\(prefix)digest", c, at: fire))
    }

    // MARK: - New things

    func announceNew(_ items: [ScrapedItem]) {
        let wanted = items.filter { $0.isMissing || $0.kind.isWork || $0.kind == .event || (announceUpdates && $0.kind.isFeed) }
        guard !wanted.isEmpty else { return }
        if wanted.count > 4 {
            let missing = wanted.filter(\.isMissing).count
            let c = content(title: "\(wanted.count) new in Schoology",
                            subtitle: "",
                            body: (missing > 0 ? "\(missing) newly missing. " : "") + wanted.prefix(4).map(\.title).joined(separator: " · "),
                            id: wanted[0].id)
            c.categoryIdentifier = "ORBIT_INFO"
            center.add(UNNotificationRequest(identifier: "new.\(UUID().uuidString)", content: c, trigger: nil))
            return
        }
        for it in wanted {
            let title: String
            if it.isMissing { title = "Missing: \(it.title)" }
            else if it.kind.isFeed { title = "\(it.author ?? it.course): \(it.kind.label.lowercased())" }
            else { title = "New \(it.kind.label.lowercased()): \(it.title)" }
            var body = it.course
            if let d = it.due { body += " · due " + d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()) }
            if it.kind.isFeed, let b = it.body { body = String(b.prefix(180)) }
            let c = content(title: title, subtitle: it.kind.isFeed ? it.course : "", body: body, id: it.id)
            if !it.kind.isWork { c.categoryIdentifier = "ORBIT_INFO" }
            if it.isMissing { c.interruptionLevel = .timeSensitive }
            center.add(UNNotificationRequest(identifier: "new.\(it.id)", content: c, trigger: nil))
        }
    }

    func announceImport(count: Int, missing: Int) {
        let c = content(title: "Orbit is connected", subtitle: "",
                        body: "Imported \(count) items from Schoology" + (missing > 0 ? ", \(missing) missing. Reminders start now." : "."), id: "")
        c.categoryIdentifier = "ORBIT_INFO"
        center.add(UNNotificationRequest(identifier: "import.\(UUID().uuidString)", content: c, trigger: nil))
    }

    // MARK: - Snooze store

    private func snoozeMap() -> [String: Date] {
        (defaults.dictionary(forKey: "snoozes") as? [String: Date] ?? [:]).filter { $0.value > Date() }
    }
    func snooze(_ id: String, for seconds: TimeInterval = 3600) {
        var m = snoozeMap(); m[id] = Date().addingTimeInterval(seconds)
        m["nag"] = Date().addingTimeInterval(seconds)
        defaults.set(m, forKey: "snoozes")
    }

    // MARK: - Delegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.content.userInfo["id"] as? String
        let action = response.actionIdentifier
        await MainActor.run {
            guard let id, !id.isEmpty else { return }
            if action == Self.doneAction {
                let ctx = Persistence.shared.mainContext
                let d = FetchDescriptor<Assignment>(predicate: #Predicate { $0.externalID == id })
                if let a = try? ctx.fetch(d).first { a.setDone(true); try? ctx.save() }
            } else if action == Self.snoozeAction {
                self.snooze(id)
            } else {
                AppRouter.shared.selectedID = id
            }
        }
        await SyncEngine.shared.afterChange()
    }
}
