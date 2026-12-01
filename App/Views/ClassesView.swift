import SwiftUI
import SwiftData

/// One card per class: open work, missing, grades and updates.
struct ClassesView: View {
    @Query private var all: [Assignment]
    @EnvironmentObject private var sync: SyncEngine
    var open: (Assignment) -> Void

    private var courses: [String] {
        Array(Set(all.map(\.course))).filter { !$0.isEmpty && $0 != "Schoology" }.sorted()
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 14)], spacing: 14) {
                ForEach(courses, id: \.self) { c in
                    NavigationLink { ClassDetailView(course: c, open: open) } label: { classCard(c) }
                        .buttonStyle(.plain)
                }
            }
            .padding(16)
            if courses.isEmpty {
                EmptyCard(text: "Your classes appear after the first Schoology sync.").padding(16)
            }
        }
        .background(OrbitBackground())
        .refreshable { await sync.syncAll() }
        .navigationTitle("Classes")
        .toolbar { OrbitToolbar() }
    }

    private func classCard(_ c: String) -> some View {
        let items = all.filter { $0.course == c }
        let openWork = items.filter { $0.isWork && !$0.isDone && !$0.isLate }
        let missing = items.filter(\.isLate)
        let updates = items.filter { $0.kind.isFeed }
        let next = openWork.min { Assignment.sortKey($0) < Assignment.sortKey($1) }
        let color = Orbit.color(for: c)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Circle().fill(color.gradient).frame(width: 34, height: 34)
                    .overlay(Text(String(c.prefix(1))).font(.headline).foregroundStyle(.white))
                Text(c).font(.headline).lineLimit(2).foregroundStyle(.primary)
                Spacer()
            }
            HStack(spacing: 16) {
                stat(openWork.count, "open", .primary)
                stat(missing.count, "missing", missing.isEmpty ? .secondary : Orbit.late)
                stat(updates.filter { !$0.isRead }.count, "new posts", .blue)
            }
            if let n = next {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.right.circle.fill").foregroundStyle(color)
                    Text(n.title).lineLimit(1)
                    Spacer()
                    if let d = n.due { Text(d.formatted(.dateTime.weekday(.abbreviated))).foregroundStyle(.secondary) }
                }
                .font(.caption)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22).fill(color).frame(height: 4)
        }
    }

    private func stat(_ n: Int, _ label: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(n)").font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(tint).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct ClassDetailView: View {
    @Query private var all: [Assignment]
    let course: String
    var open: (Assignment) -> Void

    var body: some View {
        let items = all.filter { $0.course == course }
        List {
            let missing = items.filter(\.isLate)
            if !missing.isEmpty {
                Section("Missing") { ForEach(missing) { a in row(a) } }
            }
            let upcoming = items.filter { ($0.isWork || $0.kind == .event) && !$0.isDone && !$0.isLate }.sorted { Assignment.sortKey($0) < Assignment.sortKey($1) }
            if !upcoming.isEmpty { Section("Upcoming") { ForEach(upcoming) { a in row(a) } } }
            let graded = items.filter { $0.grade != nil }
            if !graded.isEmpty { Section("Grades") { ForEach(graded) { a in row(a) } } }
            let updates = items.filter { $0.kind.isFeed }.sorted { ($0.postedAt ?? $0.firstSeenAt) > ($1.postedAt ?? $1.firstSeenAt) }
            if !updates.isEmpty { Section("Updates") { ForEach(updates.prefix(40)) { a in row(a) } } }
            let materials = items.filter { $0.kind == .material }
            if !materials.isEmpty { Section("Materials") { ForEach(materials.prefix(60)) { a in row(a) } } }
            let done = items.filter(\.isDone)
            if !done.isEmpty { Section("Done") { ForEach(done.prefix(40)) { a in row(a) } } }
        }
        .navigationTitle(course)
    }

    private func row(_ a: Assignment) -> some View {
        AssignmentRow(assignment: a).contentShape(Rectangle()).onTapGesture { open(a) }
    }
}
