import AppIntents
import SwiftData
import Foundation

/// "Hey Siri, what's due next in Orbit?" — also available in Shortcuts, Spotlight and the Action button.
struct WhatsNextIntent: AppIntent {
    static var title: LocalizedStringResource = "What's due next"
    static var description = IntentDescription("Tells you your next deadline and anything missing.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let snap = OrbitSnapshot.load()
        var parts: [String] = []
        if let n = snap.next, let d = n.due {
            parts.append("Next up is \(n.title) for \(n.course), due \(d.formatted(.relative(presentation: .named))).")
        } else {
            parts.append("Nothing is coming up. Your orbit is clear.")
        }
        let late = snap.late.count
        if late > 0 { parts.append("\(late) \(late == 1 ? "assignment is" : "assignments are") missing or late.") }
        let today = snap.dueWithin(86400)
        if today > 1 { parts.append("\(today) things are due in the next 24 hours.") }
        return .result(dialog: IntentDialog(stringLiteral: parts.joined(separator: " ")))
    }
}

/// "Add an assignment in Orbit"
struct AddAssignmentIntent: AppIntent {
    static var title: LocalizedStringResource = "Add assignment"
    static var description = IntentDescription("Adds an assignment to Orbit and schedules its reminders.")

    @Parameter(title: "Title") var name: String
    @Parameter(title: "Class", default: "Personal") var course: String
    @Parameter(title: "Due") var due: Date

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$name) for \(\.$course) due \(\.$due)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let ctx = Persistence.shared.mainContext
        ctx.insert(Assignment(title: name, course: course, due: due, source: .manual))
        try ctx.save()
        await SyncEngine.shared.afterChange()
        return .result(dialog: "Added \(name), due \(due.formatted(date: .abbreviated, time: .shortened)).")
    }
}

/// "Mark my next Orbit assignment done"
struct CompleteNextIntent: AppIntent {
    static var title: LocalizedStringResource = "Mark next assignment done"

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let ctx = Persistence.shared.mainContext
        let open = try ctx.fetch(FetchDescriptor<Assignment>()).filter { !$0.isDone && ($0.due ?? .distantPast) > Date() }
        guard let next = open.min(by: { Assignment.sortKey($0) < Assignment.sortKey($1) }) else {
            return .result(dialog: "There's nothing upcoming to mark done.")
        }
        next.setDone(true)
        try ctx.save()
        await SyncEngine.shared.afterChange()
        return .result(dialog: "Done: \(next.title). Nice work.")
    }
}

/// "Orbit briefing" — opens the app and reads the briefing aloud.
struct BriefingIntent: AppIntent {
    static var title: LocalizedStringResource = "Play Orbit briefing"
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Briefing.shared.toggle(OrbitSnapshot.load())
        return .result()
    }
}

struct OrbitShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: WhatsNextIntent(),
                    phrases: ["What's due next in \(.applicationName)", "What's due in \(.applicationName)", "\(.applicationName) check"],
                    shortTitle: "What's due next", systemImageName: "scope")
        AppShortcut(intent: AddAssignmentIntent(),
                    phrases: ["Add an assignment in \(.applicationName)", "Add homework to \(.applicationName)"],
                    shortTitle: "Add assignment", systemImageName: "plus.circle")
        AppShortcut(intent: CompleteNextIntent(),
                    phrases: ["Mark my next \(.applicationName) assignment done"],
                    shortTitle: "Mark next done", systemImageName: "checkmark.circle")
        AppShortcut(intent: BriefingIntent(),
                    phrases: ["\(.applicationName) briefing", "Play my \(.applicationName) briefing"],
                    shortTitle: "Briefing", systemImageName: "waveform")
    }
}
