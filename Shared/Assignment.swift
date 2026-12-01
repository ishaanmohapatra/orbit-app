import Foundation
import SwiftData

/// Where an item came from.
enum AssignmentSource: String, Codable, CaseIterable {
    case schoology, genesis, manual

    var label: String {
        switch self {
        case .schoology: return "Schoology"
        case .genesis: return "Genesis"
        case .manual: return "Added"
        }
    }
}

/// Anything from school: assignments, tests, discussions, events, materials,
/// course updates, messages and notifications.
@Model
final class Assignment {
    @Attribute(.unique) var externalID: String = ""
    var title: String = ""
    var course: String = ""
    var due: Date?
    var sourceRaw: String = AssignmentSource.manual.rawValue
    var kindRaw: String = ItemKind.assignment.rawValue
    var urlString: String?
    var points: String?
    var grade: String?
    var body: String?
    var author: String?
    var postedAt: Date?
    var notes: String?
    var isMissing: Bool = false
    var isDone: Bool = false
    var isRead: Bool = false
    var doneAt: Date?
    var firstSeenAt: Date = Date()
    var lastSeenAt: Date = Date()
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(externalID: String = UUID().uuidString,
         title: String,
         course: String,
         due: Date?,
         source: AssignmentSource,
         kind: ItemKind = .assignment,
         url: URL? = nil,
         points: String? = nil,
         isMissing: Bool = false) {
        self.externalID = externalID
        self.title = title
        self.course = course
        self.due = due
        self.sourceRaw = source.rawValue
        self.kindRaw = kind.rawValue
        self.urlString = url?.absoluteString
        self.points = points
        self.isMissing = isMissing
        self.isRead = source == .manual
    }

    var source: AssignmentSource {
        get { AssignmentSource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }

    var kind: ItemKind {
        get { ItemKind(rawValue: kindRaw) ?? .assignment }
        set { kindRaw = newValue.rawValue }
    }

    /// Only https links are ever opened.
    var url: URL? {
        guard let s = urlString, let u = URL(string: s), u.scheme == "https" else { return nil }
        return u
    }

    /// Something with a deadline you can finish (or miss). Manual items always count.
    var isWork: Bool { kind.isWork || source == .manual || source == .genesis }

    var isLate: Bool {
        guard isWork, !isDone else { return false }
        if isMissing { return true }
        if let due { return due < Date() }
        return false
    }

    func setDone(_ done: Bool) {
        isDone = done
        doneAt = done ? Date() : nil
        updatedAt = Date()
    }
}

extension Assignment {
    static func sortKey(_ a: Assignment) -> Date { a.due ?? .distantFuture }
}
