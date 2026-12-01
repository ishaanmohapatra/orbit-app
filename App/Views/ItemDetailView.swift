import SwiftUI
import SwiftData

/// Full view of any item: assignment, test, update, message.
struct ItemDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @EnvironmentObject private var sync: SyncEngine
    let item: Assignment
    @State private var editing = false
    @State private var explanation: String?
    @State private var explaining = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label(item.kind.label, systemImage: item.kind.symbol).font(.subheadline).foregroundStyle(.secondary)
                    Text(item.title).font(.title2.weight(.semibold)).textSelection(.enabled)
                    HStack(spacing: 6) {
                        Circle().fill(Orbit.color(for: item.course)).frame(width: 8, height: 8)
                        Text(item.course.isEmpty ? "No class" : item.course)
                    }.foregroundStyle(.secondary)

                    if item.isMissing {
                        Label(item.source == .genesis ? "Marked missing in Genesis" : "Schoology lists this as missing or overdue", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Orbit.late).font(.subheadline.weight(.semibold))
                    }

                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                        if let d = item.due {
                            GridRow { Text("Due").foregroundStyle(.secondary); Text(d.formatted(.dateTime.weekday(.wide).month().day().hour().minute())) }
                            if item.isWork && !item.isDone {
                                GridRow {
                                    Text("Time left").foregroundStyle(.secondary)
                                    TimelineView(.periodic(from: .now, by: 1)) { tl in
                                        Text(Orbit.countdown(to: d, from: tl.date)).monospacedDigit().foregroundStyle(item.isLate ? Orbit.late : Orbit.signal)
                                    }
                                }
                            }
                        }
                        if let g = item.grade { GridRow { Text("Grade").foregroundStyle(.secondary); Text(g).monospacedDigit() } }
                        if let a = item.author { GridRow { Text("From").foregroundStyle(.secondary); Text(a) } }
                        if let p = item.postedAt { GridRow { Text("Posted").foregroundStyle(.secondary); Text(p.formatted(date: .abbreviated, time: .shortened)) } }
                        GridRow { Text("Source").foregroundStyle(.secondary); Text(item.source.label) }
                        GridRow { Text("First seen").foregroundStyle(.secondary); Text(item.firstSeenAt.formatted(date: .abbreviated, time: .shortened)) }
                    }
                    .font(.subheadline)

                    if let b = item.body, !b.isEmpty {
                        Text(b).font(.body).textSelection(.enabled)
                            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 14).fill(.quaternary.opacity(0.4)))
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            Task { explaining = true; explanation = await OrbitAI.shared.summarize(item); explaining = false }
                        } label: {
                            Label(explaining ? "Thinking…" : "Explain with Orbit AI", systemImage: "sparkles")
                        }
                        .buttonStyle(.bordered).disabled(explaining)
                        if let e = explanation {
                            Text(e).font(.callout).textSelection(.enabled)
                                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 14).fill(LinearGradient(colors: [.purple.opacity(0.12), Orbit.signal.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing)))
                        }
                    }
                    if let n = item.notes, !n.isEmpty {
                        Text("Your notes").font(.headline)
                        Text(n)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        if item.isWork {
                            Button { item.setDone(!item.isDone); try? ctx.save(); dismiss() } label: {
                                Label(item.isDone ? "Mark not done" : "Mark done", systemImage: item.isDone ? "arrow.uturn.backward" : "checkmark")
                                    .frame(maxWidth: .infinity)
                            }.buttonStyle(.borderedProminent).tint(.primary).controlSize(.large)
                            Button {
                                AppRouter.shared.focusID = item.externalID
                                dismiss()
                                Task { try? await Task.sleep(nanoseconds: 450_000_000); AppRouter.shared.showFocus = true }
                            } label: {
                                Label("Start a focus session", systemImage: "timer").frame(maxWidth: .infinity)
                            }.buttonStyle(.bordered).controlSize(.large)
                            Button { NotificationScheduler.shared.snooze(item.externalID); Task { await sync.afterChange() }; dismiss() } label: {
                                Label("Snooze reminders 1 hour", systemImage: "moon.zzz").frame(maxWidth: .infinity)
                            }.buttonStyle(.bordered).controlSize(.large)
                        }
                        if let u = item.url {
                            Link(destination: u) { Label("Open in \(item.source.label)", systemImage: "arrow.up.right").frame(maxWidth: .infinity) }
                                .buttonStyle(.bordered).controlSize(.large)
                        }
                    }
                    .padding(.top, 6)
                }
                .padding(20)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if item.isWork {
                    ToolbarItem(placement: .primaryAction) { Button("Edit") { editing = true } }
                }
            }
            .sheet(isPresented: $editing) { EditAssignmentView(assignment: item) }
            .onAppear { if !item.isRead { item.isRead = true; try? ctx.save() } }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 560)
        #endif
    }
}
