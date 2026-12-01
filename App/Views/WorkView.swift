import SwiftUI
import SwiftData

enum WorkFilter: String, CaseIterable, Identifiable {
    case due = "Due", missing = "Missing", done = "Done", all = "All"
    var id: String { rawValue }
}

/// Every assignment, test and discussion, with swipe to finish or snooze.
struct WorkView: View {
    @Environment(\.modelContext) private var ctx
    @EnvironmentObject private var sync: SyncEngine
    @Query private var all: [Assignment]
    @State private var filter: WorkFilter = .due
    @State private var course: String?
    @State private var search = ""
    @State private var doneTick = 0
    var open: (Assignment) -> Void

    private var courses: [String] { Array(Set(all.filter { $0.isWork || $0.kind == .event }.map(\.course))).filter { !$0.isEmpty }.sorted() }

    private var items: [Assignment] {
        var base = all.filter { $0.isWork || $0.kind == .event }
        switch filter {
        case .due: base = base.filter { !$0.isDone && !$0.isLate }
        case .missing: base = base.filter(\.isLate)
        case .done: base = base.filter(\.isDone)
        case .all: break
        }
        if let c = course { base = base.filter { $0.course == c } }
        if !search.isEmpty {
            let q = search.lowercased()
            base = base.filter { $0.title.lowercased().contains(q) || $0.course.lowercased().contains(q) || ($0.body ?? "").lowercased().contains(q) }
        }
        return filter == .done ? base.sorted { ($0.doneAt ?? .distantPast) > ($1.doneAt ?? .distantPast) }
                               : base.sorted { Assignment.sortKey($0) < Assignment.sortKey($1) }
    }

    private var sections: [(String, [Assignment])] {
        guard filter == .due || filter == .all else { return [(filter.rawValue, items)] }
        let cal = Calendar.current
        var order: [String] = []
        var map: [String: [Assignment]] = [:]
        for a in items {
            let key: String
            if let d = a.due {
                let diff = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: d)).day ?? 0
                key = diff < 0 ? "Earlier" : diff == 0 ? "Today" : diff == 1 ? "Tomorrow" : diff < 7 ? d.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()) : diff < 14 ? "Next week" : "Later"
            } else { key = "No date" }
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(a)
        }
        return order.map { ($0, map[$0]!) }
    }

    var body: some View {
        List {
            Section {
                Picker("Show", selection: $filter) {
                    ForEach(WorkFilter.allCases) { f in
                        Text(f == .missing ? "Missing \(all.filter(\.isLate).count)" : f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            }
            if items.isEmpty {
                Section {
                    ContentUnavailableView(filter == .missing ? "Nothing missing" : "Nothing here",
                                           systemImage: filter == .missing ? "checkmark.seal" : "tray",
                                           description: Text(filter == .missing ? "You're all caught up." : "Pull down to read Schoology again."))
                }
                .listRowBackground(Color.clear)
            }
            ForEach(sections, id: \.0) { section in
                Section(section.0) {
                    ForEach(section.1) { a in
                        AssignmentRow(assignment: a)
                            .contentShape(Rectangle())
                            .onTapGesture { open(a) }
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button { withAnimation { a.setDone(!a.isDone); try? ctx.save(); doneTick += 1 } } label: {
                                    Label(a.isDone ? "Undo" : "Done", systemImage: a.isDone ? "arrow.uturn.backward" : "checkmark")
                                }
                                .tint(.green)
                            }
                            .swipeActions(edge: .trailing) {
                                Button { NotificationScheduler.shared.snooze(a.externalID); Task { await sync.afterChange() } } label: {
                                    Label("Snooze", systemImage: "moon.zzz")
                                }
                                .tint(.indigo)
                                if let u = a.url {
                                    Link(destination: u) { Label("Open", systemImage: "arrow.up.right") }.tint(.blue)
                                }
                            }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(OrbitBackground())
        .searchable(text: $search, prompt: "Search work")
        .refreshable { await sync.syncAll() }
        .navigationTitle("Work")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Menu {
                    Button("All classes") { course = nil }
                    Divider()
                    ForEach(courses, id: \.self) { c in
                        Button { course = c } label: { Label(c, systemImage: course == c ? "checkmark" : "circle.fill") }
                    }
                } label: {
                    Label(course ?? "All classes", systemImage: "line.3.horizontal.decrease.circle")
                }
            }
            OrbitToolbar()
        }
        .safeAreaInset(edge: .bottom) { SyncStatusPill() }
        .sensoryFeedback(.success, trigger: doneTick)
    }
}
