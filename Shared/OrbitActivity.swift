#if os(iOS)
import ActivityKit
import Foundation

/// Lock Screen / Dynamic Island countdown for the next deadline.
struct OrbitActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var course: String
        var due: Date
        var openCount: Int
        var lateCount: Int
    }
    var assignmentID: String
}
#endif
