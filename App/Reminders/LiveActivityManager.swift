#if os(iOS)
import ActivityKit
import Foundation

/// When the next deadline is within 12 hours, Orbit pins a live countdown to the
/// Lock Screen and Dynamic Island. It switches to the next item when you finish one.
@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    private let window: TimeInterval = 12 * 3600

    var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "liveActivityOn") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "liveActivityOn") }
    }

    func update(using snap: OrbitSnapshot) async {
        let activities = Activity<OrbitActivityAttributes>.activities
        guard isEnabled, ActivityAuthorizationInfo().areActivitiesEnabled,
              let next = snap.next, let due = next.due, due.timeIntervalSinceNow < window else {
            for a in activities { await a.end(nil, dismissalPolicy: .immediate) }
            return
        }
        let state = OrbitActivityAttributes.ContentState(title: next.title, course: next.course, due: due,
                                                          openCount: snap.items.count, lateCount: snap.late.count)
        let content = ActivityContent(state: state, staleDate: due.addingTimeInterval(1800), relevanceScore: 100)

        if let current = activities.first(where: { $0.attributes.assignmentID == next.id }) {
            await current.update(content)
            for a in activities where a.id != current.id { await a.end(nil, dismissalPolicy: .immediate) }
        } else {
            for a in activities { await a.end(nil, dismissalPolicy: .immediate) }
            _ = try? Activity.request(attributes: OrbitActivityAttributes(assignmentID: next.id), content: content, pushType: nil)
        }
    }
}
#endif
