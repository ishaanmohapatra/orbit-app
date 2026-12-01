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
    @StateObject private var progress = ProgressStore.shared
    @ObservedObject private var router = AppRouter.shared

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
                quickActions
                if let n = next { doNext(n) }
                if !missing.isEmpty { missingStrip }
                if !Insights.headsUp(all).isEmpty { headsUpSection }
                workloadCard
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
            VStack(alignment: .leading, spacing: 6) {
                Text(Date().formatted(.dateTime.weekday(.wide).month(.wide).day())).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Text(greeting).font(.system(size: 34, weight: .bold, design: .rounded))
                Text(Encourage.greetingSubline(missing: missing.count, dueToday: dueToday, streak: progress.streak))
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                NavigationLink { BadgesView() } label: { LevelChip() }.buttonStyle(.plain).padding(.top, 2)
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

    private var dueToday: Int { work.filter { !$0.isLate && ($0.due.map { Calendar.current.isDateInToday($0) } ?? false) }.count }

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
                    Button { router.focusID = a.externalID; router.showFocus = true } label: {
                        Label("Focus", systemImage: "timer").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).controlSize(.large)
                    if let u = a.url {
                        Link(destination: u) { Image(systemName: "arrow.up.right").frame(width: 30) }
                            .buttonStyle(.bordered).controlSize(.large)
                    }
                }
            }
        }
    }

    // MARK: quick actions

    private var quickActions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                quick("Plan my evening", "calendar.badge.plus", .blue) { router.showPlanner = true }
                quick("Focus 25", "timer", .purple) { router.focusID = next?.externalID; router.showFocus = true }
                quick("Ask Orbit", "sparkles", Orbit.signal) { go(.ask) }
                quick("Missing", "exclamationmark.triangle", Orbit.late) { go(.work) }
                quick("Add", "plus", .green) { router.showAdd = true }
            }
            .padding(.vertical, 2)
        }
    }

    private func quick(_ title: String, _ symbol: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30).background(Circle().fill(tint.gradient))
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            }
            .padding(.leading, 6).padding(.trailing, 14).padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: heads up

    private var headsUpSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Heads up", detail: "from teachers")
            ForEach(Insights.headsUp(all).prefix(4)) { a in
                Button { a.isRead = true; open(a) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Text(Insights.keyword(in: a)).font(.caption.weight(.heavy)).foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(Orbit.color(for: a.course).gradient))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(a.body ?? a.title).font(.subheadline).lineLimit(3).foregroundStyle(.primary).multilineTextAlignment(.leading)
                            Text("\(a.author ?? "Teacher") · \(a.course)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if !a.isRead { Circle().fill(.blue).frame(width: 8, height: 8) }
                    }
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: workload heatmap

    private var workloadCard: some View {
        let days = Insights.workload(all)
        let peak = max(days.map(\.1).max() ?? 1, 1)
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Workload, next 2 weeks").font(.subheadline.weight(.semibold))
                    Spacer()
                    if let busiest = days.max(by: { $0.1 < $1.1 }), busiest.1 >= 3 {
                        Text("Busiest: \(busiest.0.formatted(.dateTime.weekday(.abbreviated).day()))").font(.caption).foregroundStyle(Orbit.signal)
                    }
                }
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(days, id: \.0) { d in
                        VStack(spacing: 4) {
                            if d.1 > 0 { Text("\(d.1)").font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(.secondary) }
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(d.1 == 0 ? AnyShapeStyle(Color.primary.opacity(0.06))
                                      : AnyShapeStyle(LinearGradient(colors: [Orbit.signal.opacity(0.45 + 0.55 * Double(d.1) / Double(peak)), .pink.opacity(0.7)], startPoint: .bottom, endPoint: .top)))
                                .frame(height: 8 + 62 * CGFloat(d.1) / CGFloat(peak))
                                .overlay(alignment: .top) { if d.2 { Image(systemName: "star.fill").font(.system(size: 8)).foregroundStyle(.white).padding(.top, 3) } }
                            Text(d.0.formatted(.dateTime.weekday(.narrow))).font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Calendar.current.isDateInToday(d.0) ? Orbit.signal : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 100, alignment: .bottom)
                Text("★ marks a test day. Start big work two days early on the tall bars.").font(.caption2).foregroundStyle(.secondary)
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
