import Foundation

enum ItemKind: String, Codable, CaseIterable {
    case assignment, test, discussion, event, material, update, message, notification

    var label: String {
        switch self {
        case .assignment: return "Assignment"
        case .test: return "Test / quiz"
        case .discussion: return "Discussion"
        case .event: return "Event"
        case .material: return "Material"
        case .update: return "Update"
        case .message: return "Message"
        case .notification: return "Notification"
        }
    }
    var symbol: String {
        switch self {
        case .assignment: return "doc.text"
        case .test: return "checklist"
        case .discussion: return "bubble.left.and.bubble.right"
        case .event: return "calendar"
        case .material: return "folder"
        case .update: return "megaphone"
        case .message: return "envelope"
        case .notification: return "bell"
        }
    }
    /// Things with a deadline you can finish (and miss).
    var isWork: Bool { self == .assignment || self == .test || self == .discussion }
    var isFeed: Bool { self == .update || self == .message || self == .notification }
}
