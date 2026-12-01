import SwiftUI
import SwiftData

enum OrbitSection: String, CaseIterable, Identifiable {
    case due = "Due", missing = "Missing", updates = "Updates", classes = "Classes", everything = "Everything"
    var id: String { rawValue }
}

struct DashboardView: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var sync: SyncEngine
    @EnvironmentObject private var router: AppRouter
    @StateObject private var briefing = Briefing.shared
    @Query private var all: [Assignment]

    @State private var section: OrbitSection = .due
    @State private var courseFilter: String?
    @State private var search = ""
    @State private var detail: Assignment?
    @State private var showConnections = false
    @State private var showSignIn = false
    @State private var selected: String?

    // MARK: derived

    private var work: [Assignment] { all.filter { $0.isWork || $0.kind == .event } }
    private var open: [Assignment] { work.filter { !$0.isDone }.sorted { Assignment.sortKey($0) < Assignment.sortKey($1) } }
    private var missing: [Assignment] { all.filter(\.isLate).sorted { Assignment.sortKey($0) < Assignment.sortKey($1) } }
    private var feed: [Assignment] {
        all.filter { $0.kind.isFeed }.sorted { ($0.postedAt ?? $0.firstSeenAt) > ($1.postedAt ?? $1.firstSeenAt) }
    }
    private var unread: Int { feed.filter { !$0.isRead }.count }
    private var snapshot: OrbitSnapshot {
        OrbitSnapshot(items: open.map { .init(id: $0.externalID, title: $0.title, course: $0.course, due: $0.due,
                                              isMissing: $0.isMissing, source: $0.sourceRaw, kind: $0.kindRaw) })
    }
    private var courses: [String] { Array(Set(all.map { $0.course.isEmpty ? "Other" : $0.course })).sorted() }

    private func matches(_ a: Assignment) -> Bool {
        if let c = courseFilter, (a.course.isEmpty ? "Other" : a.course) != c { return false }
        guard !search.isEmpty else { return true }
        let q = search.lowercased()
        return a.title.lowercased().contains(q) || a.course.lowercased().contains(q) || (a.body ?? "").lowercased().contains(q) || (a.author ?? "").lowercased().contains(q)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if !missing.isEmpty && search.isEmpty { missingBanner }
                        if geo.size.width >= 820 {
                            HStack(alignment: .top, spacing: 24) {
                                VStack(spacing: 16) { radarCard; nextUpCard; figures }
                                    .frame(width: min(geo.size.width * 0.42, 460))
                                listArea
                            }
                        } else {
                            if search.isEmpty {
                                radarCard.frame(height: min(geo.size.width - 32, 400))
                                nextUpCard
                                figures
                            }
                            listArea
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 32)
                    .frame(maxWidth: 1240)
                    .frame(maxWidth: .infinity)
                }
                .refreshable { await sync.syncAll() }
            }
            .navigationTitle("Orbit")
            .searchable(text: $search, prompt: "Search assignments, updates, teachers")
            .toolbar { toolbar }
            .sheet(item: $detail) { a in ItemDetailView(item: a).environmentObject(sync) }
            .sheet(isPresented: $router.showAdd) { EditAssignmentView(assignment: nil) }
            .sheet(isPresented: $showSignIn) { SchoologySignInView().environmentObject(sync) }
            .sheet(isPresented: $showConnections) {
                NavigationStack { ConnectionsView().environmentObject(sync) }
                    #if os(macOS)
                    .frame(width: 560, height: 680)
                    #endif
            }
            .onChange(of: router.selectedID) { _, id in
                guard let id else { return }
                selected = id
                if let a = all.first(where: { $0.externalID == id }) { detail = a }
                router.selectedID = nil
            }
            .onChange(of: all.map(\.updatedAt)) { _, _ in Task { await sync.afterChange() } }
            .safeAreaInset(edge: .bottom) { statusBar }
            .task {
                // Wait for the notification prompt to clear before showing sign-in.
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if (sync.defaults.string(forKey: SyncEngine.schoologyStatusKey) ?? "") != "ok" && all.isEmpty { showSignIn = true }
            }
        }
    }

    // MARK: toolbar + status

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { briefing.toggle(snapshot) } label: {
                Label(briefing.isSpeaking ? "Stop briefing" : "Play briefing", systemImage: briefing.isSpeaking ? "stop.circle" : "waveform")
            }
            Button { Task { await sync.syncAll() } } label: { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
                .disabled(sync.isSyncing)
            Button { showConnections = true } label: { Label("Connections", systemImage: "gearshape") }
            Button { router.showAdd = true } label: { Label("Add", systemImage: "plus") }
        }
    }

    @ViewBuilder private var statusBar: some View {
        if sync.isSyncing || sync.lastError != nil {
            HStack(spacing: 8) {
                if sync.isSyncing { ProgressView().controlSize(.small) }
                else { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Orbit.signal) }
                Text(sync.isSyncing ? (sync.status.isEmpty ? "Reading Schoology…" : sync.status) : (sync.lastError ?? ""))
                    .font(.footnote).lineLimit(2)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .padding(.bottom, 8)
            .onTapGesture { if sync.lastError != nil { showSignIn = true } }
        }
    }

    // MARK: missing banner

    private var missingBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(missing.count == 1 ? "1 missing assignment" : "\(missing.count) missing assignments").font(.headline)
                Spacer()
                Button("See all") { section = .missing }.font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            ForEach(missing.prefix(3)) { a in
                Button { detail = a } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(a.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(a.course + (a.due.map { " · was due " + $0.formatted(.dateTime.month(.abbreviated).day()) } ?? ""))
                                .font(.caption).opacity(0.85).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
            Text(NotificationScheduler.shared.nagHours > 0 ? "Orbit reminds you every \(NotificationScheduler.shared.nagHours) h until these are cleared." : "Missing-work reminders are off.")
                .font(.caption).foregroundStyle(.white.opacity(0.8))
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Orbit.late.gradient))
    }

    // MARK: radar + next up + figures

    private var radarCard: some View {
        ZStack(alignment: .bottomLeading) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { tl in
                let t = tl.date.timeIntervalSinceReferenceDate
                RadarView(items: snapshot.items, now: tl.date, selectedID: selected,
                          sweepAngle: reduceMotion ? nil : .radians((t / 9).truncatingRemainder(dividingBy: 1) * 2 * .pi),
                          onSelect: { id in selected = id })
            }
            .padding(14)
            if open.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(all.isEmpty ? "Connect Schoology" : "Nothing in orbit").font(.headline)
                    Text(all.isEmpty ? "Sign in once and Orbit reads everything on your account." : "No open work right now.").font(.subheadline).foregroundStyle(.secondary)
                    if all.isEmpty { Button("Sign in to Schoology") { showSignIn = true }.buttonStyle(.borderedProminent).tint(Orbit.signal) }
                }.padding(18)
            } else {
                FlowLayout(spacing: 10) {
                    ForEach(Array(Set(open.map { $0.course.isEmpty ? "Other" : $0.course })).sorted(), id: \.self) { c in
                        HStack(spacing: 5) { Circle().fill(Orbit.color(for: c)).frame(width: 7, height: 7); Text(c).lineLimit(1) }
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(14)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.quaternary.opacity(0.5)))
    }

    private var focus: Assignment? {
        if let s = selected, let a = open.first(where: { $0.externalID == s }) { return a }
        return open.first { ($0.due ?? .distantPast) > Date() } ?? open.first
    }

    private var nextUpCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(selected != nil && focus?.externalID == selected ? "Selected" : "Next up").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                if selected != nil { Button("Back to next up") { selected = nil }.font(.subheadline) }
            }
            if let a = focus {
                Button { detail = a } label: { Text(a.title).font(.title2.weight(.semibold)).lineLimit(3).multilineTextAlignment(.leading) }
                    .buttonStyle(.plain)
                HStack(spacing: 6) {
                    Image(systemName: a.kind.symbol)
                    Text(a.course.isEmpty ? "No class" : a.course).lineLimit(1)
                    if let d = a.due { Text("· " + d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())) }
                }.font(.subheadline).foregroundStyle(.secondary)
                TimelineView(.periodic(from: .now, by: 1)) { tl in
                    Text(a.due.map { Orbit.countdown(to: $0, from: tl.date) } ?? "Missing")
                        .font(.system(size: 54, weight: .light, design: .rounded)).monospacedDigit()
                        .foregroundStyle(a.isLate ? Orbit.late : Orbit.signal)
                        .minimumScaleFactor(0.5).lineLimit(1)
                }
                HStack {
                    Button { withAnimation { a.setDone(true); try? ctx.save(); selected = nil } } label: { Label("Mark done", systemImage: "checkmark") }
                        .buttonStyle(.borderedProminent).tint(.primary)
                    if let u = a.url { Link(destination: u) { Label("Open", systemImage: "arrow.up.right") }.buttonStyle(.bordered) }
                }.padding(.top, 4)
            } else {
                Text("All clear").font(.title2.weight(.semibold))
                Text("Nothing open right now.").foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.quaternary))
    }

    private var figures: some View {
        let now = Date()
        let in24 = open.filter { guard let d = $0.due else { return false }; return d > now && d.timeIntervalSince(now) <= 86400 }.count
        let week = open.filter { guard let d = $0.due else { return false }; return d > now && d.timeIntervalSince(now) <= 7 * 86400 }.count
        return HStack(spacing: 10) {
            Figure(value: in24, label: "due in 24 h", tint: Orbit.signal)
            Figure(value: week, label: "this week", tint: .primary)
            Figure(value: missing.count, label: "missing", tint: Orbit.late)
            Figure(value: unread, label: "new updates", tint: .blue)
        }
    }

    // MARK: lists

    private var listArea: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Show", selection: $section) {
                ForEach(OrbitSection.allCases) { s in
                    Text(s == .missing && !missing.isEmpty ? "Missing \(missing.count)" : s == .updates && unread > 0 ? "Updates \(unread)" : s.rawValue).tag(s)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if section != .classes {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Chip("All classes", on: courseFilter == nil) { courseFilter = nil }
                        ForEach(courses, id: \.self) { c in Chip(c, on: courseFilter == c, dot: Orbit.color(for: c)) { courseFilter = c } }
                    }
                }
            }

            switch section {
            case .due: dueList
            case .missing: flatList(missing.filter(matches), empty: "Nothing missing. Nice.")
            case .updates: updatesList
            case .classes: classesList
            case .everything: everythingList
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var dueList: some View {
        let items = open.filter(matches)
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var order: [String] = []
        var map: [String: [Assignment]] = [:]
        for a in items {
            let key: String = a.isLate ? "0late" : a.due.map { "1" + String(Int(cal.startOfDay(for: $0).timeIntervalSince1970)) } ?? "9none"
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(a)
        }
        order.sort()
        return VStack(alignment: .leading, spacing: 4) {
            if items.isEmpty { EmptyCard(text: all.isEmpty ? "Sign in to Schoology in Connections to fill this in." : "Nothing due.") }
            ForEach(order, id: \.self) { key in
                let group = map[key] ?? []
                let header: (String, String) = {
                    if key == "0late" { return ("Overdue", "needs attention") }
                    if key == "9none" { return ("No date", "") }
                    let d = Date(timeIntervalSince1970: TimeInterval(Int(key.dropFirst()) ?? 0))
                    let diff = cal.dateComponents([.day], from: today, to: d).day ?? 0
                    return (diff == 0 ? "Today" : diff == 1 ? "Tomorrow" : d.formatted(.dateTime.weekday(.wide)), d.formatted(.dateTime.month(.abbreviated).day()))
                }()
                Divider().padding(.top, 6)
                HStack(alignment: .firstTextBaseline) {
                    Text(header.0).font(.headline).foregroundStyle(key == "0late" ? Orbit.late : .primary)
                    Text(header.1).font(.subheadline).foregroundStyle(.secondary)
                }.padding(.top, 4)
                ForEach(group) { a in row(a) }
            }
        }
    }

    private func flatList(_ items: [Assignment], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if items.isEmpty { EmptyCard(text: empty) }
            ForEach(items) { a in row(a) }
        }
    }

    private var updatesList: some View {
        let items = feed.filter(matches)
        return VStack(alignment: .leading, spacing: 10) {
            if unread > 0 {
                Button("Mark all read") { for a in feed where !a.isRead { a.isRead = true }; try? ctx.save() }.font(.subheadline)
            }
            if items.isEmpty { EmptyCard(text: "No updates yet. Course posts, messages and notifications appear here.") }
            ForEach(items.prefix(300)) { a in
                Button { a.isRead = true; try? ctx.save(); detail = a } label: { UpdateCard(item: a) }.buttonStyle(.plain)
            }
        }
    }

    private var classesList: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(courses, id: \.self) { c in
                let items = all.filter { ($0.course.isEmpty ? "Other" : $0.course) == c }
                let openWork = items.filter { $0.isWork && !$0.isDone }
                let miss = items.filter(\.isLate)
                let graded = items.filter { $0.grade != nil }
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(items.sorted { ($0.due ?? $0.postedAt ?? $0.firstSeenAt) > ($1.due ?? $1.postedAt ?? $1.firstSeenAt) }.prefix(60)) { a in row(a) }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Circle().fill(Orbit.color(for: c)).frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c).font(.headline).lineLimit(1)
                            Text("\(openWork.count) open · \(miss.count) missing · \(graded.count) graded · \(items.filter { $0.kind.isFeed }.count) updates")
                                .font(.caption).foregroundStyle(miss.isEmpty ? .secondary : Orbit.late)
                        }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.quaternary.opacity(0.4)))
            }
            if courses.isEmpty { EmptyCard(text: "Your classes appear after the first sync.") }
        }
    }

    private var everythingList: some View {
        let items = all.filter(matches).sorted { ($0.due ?? $0.postedAt ?? $0.firstSeenAt) > ($1.due ?? $1.postedAt ?? $1.firstSeenAt) }
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(items.count) items from Schoology, Genesis and you").font(.subheadline).foregroundStyle(.secondary)
            ForEach(ItemKind.allCases, id: \.self) { k in
                let group = items.filter { $0.kind == k }
                if !group.isEmpty {
                    Divider().padding(.top, 6)
                    Label("\(k.label) · \(group.count)", systemImage: k.symbol).font(.headline).padding(.top, 4)
                    ForEach(group.prefix(150)) { a in row(a) }
                }
            }
        }
    }

    private func row(_ a: Assignment) -> some View {
        AssignmentRow(assignment: a, highlighted: a.externalID == selected)
            .contentShape(Rectangle())
            .onTapGesture { if a.kind.isFeed { a.isRead = true }; detail = a }
            .contextMenu {
                if a.isWork { Button(a.isDone ? "Mark not done" : "Mark done") { a.setDone(!a.isDone); try? ctx.save() } }
                Button("Snooze reminders 1 hour") { NotificationScheduler.shared.snooze(a.externalID); Task { await sync.afterChange() } }
                if a.due != nil { Button("Show on radar") { selected = a.externalID } }
                if let u = a.url { Link("Open in \(a.source.label)", destination: u) }
                if a.source == .manual { Button("Delete", role: .destructive) { ctx.delete(a); try? ctx.save() } }
            }
    }
}

// MARK: - Pieces

struct EmptyCard: View {
    let text: String
    var body: some View {
        Text(text).foregroundStyle(.secondary).padding(22).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])).foregroundStyle(.quaternary))
    }
}

struct UpdateCard: View {
    let item: Assignment
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if !item.isRead { Circle().fill(Color.blue).frame(width: 8, height: 8) }
                Image(systemName: item.kind.symbol).foregroundStyle(.secondary)
                Text(item.author ?? item.kind.label).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(item.course).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Text((item.postedAt ?? item.firstSeenAt).formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary)
            }
            Text(item.body ?? item.title).font(.body).lineLimit(4).foregroundStyle(.primary).multilineTextAlignment(.leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.quaternary.opacity(item.isRead ? 0.3 : 0.6)))
    }
}

struct Figure: View {
    let value: Int; let label: String; let tint: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)").font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(tint)
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.quaternary.opacity(0.5)))
    }
}

struct Chip: View {
    let title: String; let on: Bool; var dot: Color? = nil; let action: () -> Void
    init(_ title: String, on: Bool, dot: Color? = nil, action: @escaping () -> Void) { self.title = title; self.on = on; self.dot = dot; self.action = action }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let dot { Circle().fill(dot).frame(width: 7, height: 7) }
                Text(title).lineLimit(1)
            }
            .font(.subheadline)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .foregroundStyle(on ? AnyShapeStyle(.background) : AnyShapeStyle(.primary))
            .background(Capsule().fill(on ? Color.primary : Color.clear))
            .overlay(Capsule().strokeBorder(on ? Color.clear : Color.secondary.opacity(0.35)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct AssignmentRow: View {
    @Environment(\.modelContext) private var ctx
    let assignment: Assignment
    var highlighted = false

    var body: some View {
        let a = assignment
        HStack(alignment: .center, spacing: 12) {
            if a.isWork {
                Button {
                    withAnimation(.snappy) { a.setDone(!a.isDone); try? ctx.save() }
                } label: {
                    ZStack {
                        Circle().strokeBorder(a.isLate ? Orbit.late : Orbit.color(for: a.course), lineWidth: 2)
                        if a.isDone {
                            Circle().fill(Orbit.color(for: a.course)).padding(4)
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        }
                    }.frame(width: 24, height: 24).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(a.isDone ? "Mark not done" : "Mark done")
            } else {
                Image(systemName: a.kind.symbol).foregroundStyle(Orbit.color(for: a.course)).frame(width: 44, height: 44)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(a.title).font(.body.weight(.medium)).strikethrough(a.isDone).foregroundStyle(a.isDone ? .secondary : .primary).lineLimit(2)
                HStack(spacing: 8) {
                    Text(a.course.isEmpty ? "No class" : a.course).lineLimit(1)
                    if a.isMissing { Tag(text: "Missing", tint: Orbit.late) }
                    if a.kind != .assignment { Tag(text: a.kind.label, tint: .secondary) }
                    if a.source == .genesis || a.source == .manual { Tag(text: a.source.label, tint: .secondary) }
                    if let g = a.grade { Text(g).monospacedDigit() }
                }.font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let d = a.due {
                Text(a.isLate || d.timeIntervalSinceNow > 6 * 86400 ? d.formatted(.dateTime.month(.abbreviated).day()) : d.formatted(date: .omitted, time: .shortened))
                    .font(.subheadline).monospacedDigit().foregroundStyle(a.isLate ? Orbit.late : .secondary)
            }
        }
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 12).fill(Orbit.signal.opacity(highlighted ? 0.08 : 0)))
    }
}

struct Tag: View {
    let text: String; let tint: Color
    var body: some View {
        Text(text).font(.caption2.weight(.medium)).padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(tint.opacity(0.12))).foregroundStyle(tint)
    }
}

/// Simple wrapping layout for legends.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, width: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > maxW, x > 0 { x = 0; y += rowH + spacing / 2; rowH = 0 }
            x += s.width + spacing; rowH = max(rowH, s.height); width = max(width, x)
        }
        return CGSize(width: min(width, maxW), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowH + spacing / 2; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
    }
}
