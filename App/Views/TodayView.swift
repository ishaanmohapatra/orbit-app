import SwiftUI
import SwiftData

struct TodayView: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var sync: SyncEngine
    @StateObject private var ai = OrbitAI.shared
    @StateObject private var briefingVoice = Briefing.shared
    @Query private var all: [Assignment]
    @State private var doneTick = 0

    var open: (Assignment) -> Void
    var go: (OrbitTab) -> Void
    var settings: () -> Void

    private var work: [Assignment] { all.filter { $0.isWork && !$0.isDone } }
    private var missing: [Assignment] { all.filter(\.isLate).sorted { $0.priority > $1.priority } }
    private var next: Assignment? { work.filter { !$0.isLate }.max { $0.priority < $1.priority } ?? work.first }
    private var week: (done: Int, total: Int) {
        let end = Date().addingTimeInterval(7 * 86400), start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-2 * 86400)
        let inWeek = all.filter { $0.isWork && ($0.due.map { $0 >= start && $0 <= end } ?? false) }
        return (inWeek.filter(\.isDone).count, inWeek.count)
    }
    private var upcomingDays: [(Date, [Assignment])] {
        let cal = Calendar.current
        let items = all.filter { ($0.isWork || $0.kind == .event) && !$0.isDone && !$0.isLate && ($0.due ?? .distantFuture) < Date().addingTimeInterval(7 * 86400) }
        let grouped = Dictionary(grouping: items) { cal.startOfDay(for: $0.due ?? Date()) }
        return grouped.keys.sorted().map { ($0, grouped[$0]!.sorted { Assignment.sortKey($0) < Assignment.sortKey($1) }) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if !RemoteConfig.current.announcement.isEmpty {
                    Card { Label(RemoteConfig.current.announcement, systemImage: "info.circle").font(.subheadline) }
                }
                UpdateBanner()
                briefingCard
                if let n = next { doNext(n) }
                if !missing.isEmpty { missingStrip }
                weekTimeline
                radarCard
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .background(OrbitBackground())
        .refreshable { await sync.syncAll(); await ai.makeBriefing(force: true) }
        .navigationTitle("Today")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { OrbitToolbar() }
        .safeAreaInset(edge: .bottom) { SyncStatusPill() }
        .task { await ai.makeBriefing() }
        .sensoryFeedback(.success, trigger: doneTick)
    }

    // MARK: header

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Date().formatted(.dateTime.weekday(.wide).month(.wide).day())).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Text(greeting).font(.system(size: 32, weight: .bold, design: .rounded))
                Text(summaryLine).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            ProgressRing(done: week.done, total: week.total)
        }
        .padding(.top, 8)
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening"
    }

    private var summaryLine: String {
        let due24 = work.filter { ($0.due ?? .distantFuture).timeIntervalSinceNow < 86400 && !$0.isLate }.count
        var parts: [String] = []
        if !missing.isEmpty { parts.append("\(missing.count) missing") }
        parts.append(due24 == 0 ? "nothing due in 24 h" : "\(due24) due in 24 h")
        return parts.joined(separator: " · ")
    }

    // MARK: AI briefing

    private var briefingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Orbit briefing", systemImage: "sparkles").font(.subheadline.weight(.semibold))
                Spacer()
                Button { briefingVoice.toggle(OrbitSnapshot(items: work.map(\.snapshotItem))) } label: {
                    Image(systemName: briefingVoice.isSpeaking ? "stop.circle.fill" : "speaker.wave.2.circle.fill").font(.title2)
                }
                .buttonStyle(.plain).accessibilityLabel("Read briefing aloud")
                Button { Task { await ai.makeBriefing(force: true) } } label: { Image(systemName: "arrow.clockwise.circle.fill").font(.title2) }
                    .buttonStyle(.plain).accessibilityLabel("Refresh briefing")
            }
            .foregroundStyle(.white)
            if let b = ai.briefing {
                Text(b).font(.callout).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            } else {
                HStack { ProgressView().tint(.white); Text("Thinking about your day…").foregroundStyle(.white.opacity(0.85)) }
            }
            Button { go(.ask) } label: {
                Label("Ask Orbit anything", systemImage: "bubble.left.and.text.bubble.right").font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.white.opacity(0.18), in: Capsule())
            }
            .buttonStyle(.plain).foregroundStyle(.white)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.12, green: 0.13, blue: 0.22), Color(red: 0.36, green: 0.16, blue: 0.55), Orbit.signal.opacity(0.9)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .shadow(color: .purple.opacity(0.25), radius: 18, y: 8)
    }

    // MARK: do next

    private func doNext(_ a: Assignment) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Do next").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Tag(text: a.kind.label, tint: Orbit.color(for: a.course))
                }
                Button { open(a) } label: {
                    Text(a.title).font(.title2.weight(.bold)).multilineTextAlignment(.leading).foregroundStyle(.primary)
                }.buttonStyle(.plain)
                HStack(spacing: 6) {
                    Circle().fill(Orbit.color(for: a.course)).frame(width: 8, height: 8)
                    Text(a.course).lineLimit(1)
                    if let d = a.due { Text("· " + d.formatted(.dateTime.weekday(.abbreviated).hour().minute())) }
                }
                .font(.subheadline).foregroundStyle(.secondary)
                if let d = a.due {
                    TimelineView(.periodic(from: .now, by: 1)) { tl in
                        Text(Orbit.countdown(to: d, from: tl.date))
                            .font(.system(size: 48, weight: .light, design: .rounded)).monospacedDigit()
                            .foregroundStyle(a.isLate ? Orbit.late : Orbit.signal)
                            .contentTransition(.numericText())
                    }
                }
                HStack(spacing: 10) {
                    Button { withAnimation(.snappy) { a.setDone(true); try? ctx.save(); doneTick += 1 } } label: {
                        Label("Done", systemImage: "checkmark").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    if let u = a.url {
                        Link(destination: u) { Label("Open", systemImage: "arrow.up.right").frame(maxWidth: .infinity) }
                            .buttonStyle(.bordered).controlSize(.large)
                    }
                }
            }
        }
    }

    // MARK: missing

    private var missingStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionTitle(title: "Missing", detail: "\(missing.count)")
                Button("See all") { go(.work) }.font(.subheadline.weight(.semibold))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(missing.prefix(12)) { a in
                        Button { open(a) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                Text(a.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                                Text(a.course).font(.caption).lineLimit(1).opacity(0.85)
                                if let d = a.due { Text("was due " + d.formatted(.dateTime.month(.abbreviated).day())).font(.caption2).opacity(0.8) }
                            }
                            .foregroundStyle(.white)
                            .padding(14)
                            .frame(width: 170, height: 130, alignment: .topLeading)
                            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Orbit.late.gradient))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Mark done") { a.setDone(true); try? ctx.save(); doneTick += 1 }
                            Button("Snooze 1 hour") { NotificationScheduler.shared.snooze(a.externalID); Task { await sync.afterChange() } }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            Text(NotificationScheduler.shared.nagHours > 0 ? "Orbit reminds you every \(NotificationScheduler.shared.nagHours) h until these are cleared." : "Missing-work reminders are off.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: next 7 days

    private var weekTimeline: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Next 7 days")
            if upcomingDays.isEmpty {
                EmptyCard(text: all.isEmpty ? "Sign in to Schoology (Settings) and your week appears here." : "Nothing due in the next week.")
            }
            ForEach(upcomingDays, id: \.0) { entry in
                let day = entry.0
                let items = entry.1
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 0) {
                        Text(day.formatted(.dateTime.weekday(.abbreviated))).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(day.formatted(.dateTime.day())).font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundStyle(Calendar.current.isDateInToday(day) ? Orbit.signal : .primary)
                    }
                    .frame(width: 44)
                    VStack(spacing: 8) {
                        ForEach(items) { a in
                            Button { open(a) } label: {
                                HStack(spacing: 10) {
                                    RoundedRectangle(cornerRadius: 2).fill(Orbit.color(for: a.course)).frame(width: 4)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(a.title).font(.subheadline.weight(.semibold)).lineLimit(1).foregroundStyle(.primary)
                                        Text(a.course).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    if a.kind != .assignment { Image(systemName: a.kind.symbol).foregroundStyle(.secondary) }
                                    if let d = a.due { Text(d.formatted(date: .omitted, time: .shortened)).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                                }
                                .padding(10)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: radar

    private var radarCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("Orbit radar").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { tl in
                    let t = tl.date.timeIntervalSinceReferenceDate
                    RadarView(items: work.map(\.snapshotItem), now: tl.date,
                              sweepAngle: reduceMotion ? nil : .radians((t / 9).truncatingRemainder(dividingBy: 1) * 2 * .pi),
                              onSelect: { id in if let a = all.first(where: { $0.externalID == id }) { open(a) } })
                }
                .aspectRatio(1, contentMode: .fit)
                .frame(maxHeight: 360)
                .frame(maxWidth: .infinity)
            }
        }
    }
}
