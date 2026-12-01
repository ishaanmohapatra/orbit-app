#if os(macOS)
import SwiftUI
import SwiftData
import AppKit

/// Live countdown to the next deadline in the Mac menu bar, e.g. "◉ Bio 3h 12m".
struct MenuBarLabel: View {
    @Query private var all: [Assignment]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { tl in
            let next = all.filter { $0.isWork && !$0.isDone && ($0.due ?? .distantPast) > tl.date }
                .min { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
            let late = all.filter(\.isLate).count
            HStack(spacing: 4) {
                Image(systemName: late > 0 ? "exclamationmark.circle" : "smallcircle.filled.circle")
                if let n = next, let d = n.due {
                    Text("\(String((n.course.isEmpty ? n.title : n.course).prefix(10))) \(Orbit.countdown(to: d, from: tl.date))")
                } else {
                    Text("Clear")
                }
            }
        }
        .modelContainer(Persistence.shared)
    }
}

struct MenuBarContent: View {
    @Environment(\.modelContext) private var ctx
    @EnvironmentObject private var sync: SyncEngine
    @Query private var all: [Assignment]

    private var open: [Assignment] {
        all.filter { $0.isWork && !$0.isDone }.sorted { ($0.isLate ? 0 : 1, Assignment.sortKey($0)) < ($1.isLate ? 0 : 1, Assignment.sortKey($1)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Orbit").font(.headline)
                Spacer()
                Button { Task { await sync.syncAll() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Sync now")
            }
            let snap = OrbitSnapshot(items: open.map { .init(id: $0.externalID, title: $0.title, course: $0.course, due: $0.due, isMissing: $0.isMissing, source: $0.sourceRaw, kind: $0.kindRaw) })
            RadarView(items: snap.items, showLabels: false).frame(height: 150)
            if open.isEmpty { Text("Nothing open.").foregroundStyle(.secondary) }
            ForEach(open.prefix(7)) { a in
                HStack(spacing: 8) {
                    Button { a.setDone(true); try? ctx.save(); Task { await sync.afterChange() } } label: {
                        Circle().strokeBorder(Orbit.color(for: a.course), lineWidth: 2).frame(width: 16, height: 16)
                    }.buttonStyle(.plain).help("Mark done")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(a.title).lineLimit(1)
                        Text(a.course).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(a.due.map { Orbit.countdown(to: $0) } ?? "Missing")
                        .font(.caption).monospacedDigit().foregroundStyle(a.isLate ? Orbit.late : .secondary)
                }
            }
            Divider()
            HStack {
                Button("Briefing") { Briefing.shared.toggle(snap) }
                Button("Open Orbit") { NSApp.activate(ignoringOtherApps: true); NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil) }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }.buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 320)
    }
}
#endif
