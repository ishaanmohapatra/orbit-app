import SwiftUI
import SwiftData

/// Teacher posts, messages and notifications, newest first.
struct UpdatesView: View {
    @Environment(\.modelContext) private var ctx
    @EnvironmentObject private var sync: SyncEngine
    @StateObject private var ai = OrbitAI.shared
    @Query private var all: [Assignment]
    @State private var course: String?
    @State private var search = ""
    @State private var digest: String?
    @State private var digesting = false
    var open: (Assignment) -> Void

    private var feed: [Assignment] {
        all.filter { $0.kind.isFeed }
            .filter { course == nil || $0.course == course }
            .filter { search.isEmpty || ($0.body ?? $0.title).lowercased().contains(search.lowercased()) || ($0.author ?? "").lowercased().contains(search.lowercased()) }
            .sorted { ($0.postedAt ?? $0.firstSeenAt) > ($1.postedAt ?? $1.firstSeenAt) }
    }
    private var unread: [Assignment] { feed.filter { !$0.isRead } }
    private var courses: [String] { Array(Set(all.filter { $0.kind.isFeed }.map(\.course))).filter { !$0.isEmpty }.sorted() }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Chip("All", on: course == nil) { course = nil }
                        ForEach(courses, id: \.self) { c in Chip(c, on: course == c, dot: Orbit.color(for: c)) { course = c } }
                    }
                }
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("What teachers said this week", systemImage: "sparkles").font(.subheadline.weight(.semibold))
                            Spacer()
                            if digesting { ProgressView().controlSize(.small) }
                        }
                        if let d = digest { Text(d).font(.callout).textSelection(.enabled) }
                        else {
                            Button("Summarize with Orbit AI") {
                                Task {
                                    digesting = true
                                    digest = await ai.summarizeUpdates()
                                    digesting = false
                                }
                            }
                            .disabled(digesting || feed.isEmpty)
                        }
                    }
                }
                if feed.isEmpty {
                    EmptyCard(text: "No updates yet. Course posts, messages and notifications from Schoology appear here.")
                }
                ForEach(feed.prefix(300)) { a in
                    Button { a.isRead = true; try? ctx.save(); open(a) } label: { UpdateCard(item: a) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .background(OrbitBackground())
        .searchable(text: $search, prompt: "Search updates")
        .refreshable { await sync.syncAll() }
        .navigationTitle("Updates")
        .toolbar {
            if !unread.isEmpty {
                ToolbarItem(placement: .navigation) {
                    Button("Mark all read") { for a in unread { a.isRead = true }; try? ctx.save() }
                }
            }
            OrbitToolbar()
        }
        .safeAreaInset(edge: .bottom) { SyncStatusPill() }
    }
}
