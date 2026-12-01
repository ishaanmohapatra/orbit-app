import Foundation
import SwiftUI

/// A lightweight copy of open work that the app writes into the shared App Group
/// container, so widgets, the Live Activity and Siri can read it without opening the database.
struct OrbitSnapshot: Codable, Equatable {
    struct Item: Codable, Equatable, Identifiable, Hashable {
        var id: String
        var title: String
        var course: String
        var due: Date?
        var isMissing: Bool
        var source: String
        var kind: String = "assignment"
    }

    var generatedAt: Date = Date()
    var items: [Item] = []

    // MARK: derived

    var upcoming: [Item] {
        items.filter { ($0.due ?? .distantPast) > Date() }
            .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
    }
    /// Work that is missing or past due (events don't count).
    var late: [Item] {
        items.filter { $0.isMissing || ($0.kind != "event" && ($0.due.map { $0 < Date() } ?? false)) }
    }
    var next: Item? { upcoming.first }
    func dueWithin(_ interval: TimeInterval) -> Int {
        let now = Date()
        return items.filter { guard let d = $0.due else { return false }; return d > now && d.timeIntervalSince(now) <= interval }.count
    }

    // MARK: storage

    static var appGroup: String {
        (Bundle.main.object(forInfoDictionaryKey: "OrbitAppGroup") as? String) ?? "group.com.mohapatra.orbit"
    }

    /// Shared App Group folder; if the signing setup has no App Group (some sideload tools),
    /// falls back to the app's own Application Support (widgets then show placeholders).
    static var folder: URL? {
        if let g = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) { return g }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        if let dir { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        return dir
    }

    static var fileURL: URL? { folder?.appendingPathComponent("orbit-snapshot.json") }

    static var hasAppGroup: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) != nil
    }

    static func load() -> OrbitSnapshot {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return OrbitSnapshot() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(OrbitSnapshot.self, from: data)) ?? OrbitSnapshot()
    }

    func save() {
        guard let url = Self.fileURL else { return }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(self) { try? data.write(to: url, options: .atomic) }
    }

    static let preview = OrbitSnapshot(items: [
        .init(id: "1", title: "Lab report: enzyme rates", course: "Biology", due: Date().addingTimeInterval(3600 * 5), isMissing: false, source: "schoology"),
        .init(id: "2", title: "Unit 4 problem set", course: "Precalculus", due: Date().addingTimeInterval(3600 * 26), isMissing: false, source: "schoology"),
        .init(id: "3", title: "Gatsby essay draft", course: "English", due: Date().addingTimeInterval(3600 * 70), isMissing: false, source: "schoology"),
        .init(id: "4", title: "Vocab quiz corrections", course: "Spanish", due: Date().addingTimeInterval(-3600 * 20), isMissing: true, source: "genesis"),
        .init(id: "5", title: "DBQ outline", course: "History", due: Date().addingTimeInterval(3600 * 150), isMissing: false, source: "schoology")
    ])
}

// MARK: - Look

enum Orbit {
    static let signal = Color(red: 1.0, green: 0.31, blue: 0.0)          // #FF4F00
    static let late = Color(red: 0.84, green: 0.16, blue: 0.22)
    static let palette: [Color] = [
        Color(red: 0.18, green: 0.42, blue: 1.0),
        Color(red: 0.05, green: 0.62, blue: 0.43),
        Color(red: 0.61, green: 0.32, blue: 0.88),
        Color(red: 0.88, green: 0.14, blue: 0.37),
        Color(red: 0.03, green: 0.57, blue: 0.70),
        Color(red: 0.75, green: 0.52, blue: 0.0),
        Color(red: 0.36, green: 0.39, blue: 0.46),
        Color(red: 0.85, green: 0.27, blue: 0.94),
        Color(red: 0.09, green: 0.64, blue: 0.29)
    ]

    /// Stable colour per class name.
    static func color(for course: String) -> Color {
        var h: UInt32 = 5381
        for b in course.utf8 { h = (h &* 33) &+ UInt32(b) }
        return palette[Int(h % UInt32(palette.count))]
    }

    /// "2d 4h", "3h 12m", "18m", "5h late"
    static func countdown(to date: Date, from now: Date = Date()) -> String {
        let s = Int(date.timeIntervalSince(now))
        let a = abs(s)
        let d = a / 86400, h = (a % 86400) / 3600, m = (a % 3600) / 60
        let core = d > 0 ? "\(d)d \(h)h" : h > 0 ? "\(h)h \(m)m" : "\(m)m"
        return s < 0 ? "\(core) late" : core
    }
}
