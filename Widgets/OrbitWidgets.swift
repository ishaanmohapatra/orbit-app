import WidgetKit
import SwiftUI
#if os(iOS)
import ActivityKit
#endif

// MARK: - Timeline

struct OrbitEntry: TimelineEntry {
    let date: Date
    let snap: OrbitSnapshot
}

struct OrbitProvider: TimelineProvider {
    func placeholder(in context: Context) -> OrbitEntry { OrbitEntry(date: Date(), snap: .preview) }
    func getSnapshot(in context: Context, completion: @escaping (OrbitEntry) -> Void) {
        let s = OrbitSnapshot.load()
        completion(OrbitEntry(date: Date(), snap: context.isPreview && s.items.isEmpty ? .preview : s))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<OrbitEntry>) -> Void) {
        let snap = OrbitSnapshot.load()
        let now = Date()
        // Re-draw every 15 minutes for the next 6 hours so blips drift inward and counts stay right.
        let entries = (0..<24).map { OrbitEntry(date: now.addingTimeInterval(Double($0) * 900), snap: snap) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

// MARK: - Next up

struct NextUpView: View {
    @Environment(\.widgetFamily) private var family
    let entry: OrbitEntry

    private var snap: OrbitSnapshot { entry.snap }
    private var next: OrbitSnapshot.Item? { snap.upcoming.first { ($0.due ?? .distantPast) > entry.date } }

    var body: some View {
        #if os(iOS)
        if family == .accessoryInline { inline }
        else if family == .accessoryCircular { circular }
        else if family == .accessoryRectangular { rectangular }
        else { system }
        #else
        system
        #endif
    }

    #if os(iOS)
    @ViewBuilder private var inline: some View {
        if let n = next, let d = n.due { Text("\(n.course): \(Orbit.countdown(to: d, from: entry.date))") } else { Text("Orbit: all clear") }
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Text("\(snap.dueWithin(86400))").font(.title2.weight(.semibold))
                Text("24h").font(.caption2)
            }
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let n = next, let d = n.due {
                Text(n.title).font(.headline).lineLimit(1)
                Text(n.course).font(.caption).lineLimit(1)
                Text(d, style: .relative).font(.caption).monospacedDigit()
            } else {
                Text("All clear").font(.headline)
                Text("Nothing due soon").font(.caption)
            }
        }
    }
    #endif

    private var system: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Next up").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if !snap.late.isEmpty {
                    Label("\(snap.late.count)", systemImage: "exclamationmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(Orbit.late)
                }
            }
            if let n = next, let d = n.due {
                Text(n.title).font(.headline).lineLimit(family == .systemSmall ? 2 : 1)
                HStack(spacing: 4) {
                    Circle().fill(Orbit.color(for: n.course)).frame(width: 6, height: 6)
                    Text(n.course).lineLimit(1)
                }.font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(d, style: .relative)
                    .font(.system(size: family == .systemSmall ? 24 : 30, weight: .light, design: .rounded))
                    .monospacedDigit().foregroundStyle(Orbit.signal).minimumScaleFactor(0.6).lineLimit(1)
                if family != .systemSmall {
                    ForEach(Array(snap.upcoming.filter { ($0.due ?? .distantPast) > entry.date }.dropFirst().prefix(2))) { it in
                        HStack {
                            Circle().fill(Orbit.color(for: it.course)).frame(width: 6, height: 6)
                            Text(it.title).lineLimit(1)
                            Spacer()
                            if let dd = it.due { Text(Orbit.countdown(to: dd, from: entry.date)).monospacedDigit().foregroundStyle(.secondary) }
                        }.font(.caption)
                    }
                }
            } else {
                Spacer()
                Text("All clear").font(.title3.weight(.semibold))
                Text("Nothing due soon").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct NextUpWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OrbitNextUp", provider: OrbitProvider()) { entry in
            NextUpView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Next up")
        .description("Your next deadline with a live countdown.")
        #if os(iOS)
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryInline, .accessoryCircular, .accessoryRectangular])
        #else
        .supportedFamilies([.systemSmall, .systemMedium])
        #endif
    }
}

// MARK: - Radar

struct RadarWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: OrbitEntry
    var body: some View {
        let items = entry.snap.items
        HStack(spacing: 14) {
            RadarView(items: items, now: entry.date, showLabels: family == .systemLarge)
                .aspectRatio(1, contentMode: .fit)
            if family == .systemMedium {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(entry.snap.dueWithin(86400)) due in 24 h").font(.subheadline.weight(.semibold)).foregroundStyle(Orbit.signal)
                    Text("\(entry.snap.dueWithin(7 * 86400)) this week").font(.subheadline)
                    if !entry.snap.late.isEmpty { Text("\(entry.snap.late.count) missing or late").font(.subheadline).foregroundStyle(Orbit.late) }
                    Spacer(minLength: 0)
                    if let n = entry.snap.upcoming.first { Text(n.title).font(.caption).lineLimit(2).foregroundStyle(.secondary) }
                }
            }
        }
    }
}

struct RadarWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OrbitRadar", provider: OrbitProvider()) { entry in
            RadarWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Orbit radar")
        .description("Every assignment as a blip, falling inward as its deadline nears.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

// MARK: - Live Activity (iOS)

#if os(iOS)
struct OrbitLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: OrbitActivityAttributes.self) { ctx in
            let s = ctx.state
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Orbit.signal.opacity(0.25), lineWidth: 4)
                    Circle().fill(Orbit.signal).frame(width: 12, height: 12)
                }.frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title).font(.headline).lineLimit(1)
                    Text(s.course + (s.lateCount > 0 ? " · \(s.lateCount) late" : "")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(timerInterval: Date()...max(s.due, Date()), countsDown: true)
                    .font(.system(size: 28, weight: .light, design: .rounded)).monospacedDigit()
                    .foregroundStyle(Orbit.signal).multilineTextAlignment(.trailing).frame(maxWidth: 120)
            }
            .padding(16)
            .activityBackgroundTint(Color.black.opacity(0.75))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            let s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "scope").font(.title2).foregroundStyle(Orbit.signal)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(timerInterval: Date()...max(s.due, Date()), countsDown: true)
                        .font(.title3.weight(.light)).monospacedDigit().foregroundStyle(Orbit.signal).frame(maxWidth: 90)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).font(.headline).lineLimit(1)
                        Text("\(s.course) · due \(s.due.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: "scope").foregroundStyle(Orbit.signal)
            } compactTrailing: {
                Text(timerInterval: Date()...max(s.due, Date()), countsDown: true)
                    .monospacedDigit().frame(maxWidth: 56).foregroundStyle(Orbit.signal)
            } minimal: {
                Image(systemName: "scope").foregroundStyle(Orbit.signal)
            }
        }
    }
}
#endif

// MARK: - Bundle

@main
struct OrbitWidgetBundle: WidgetBundle {
    var body: some Widget {
        NextUpWidget()
        RadarWidget()
        #if os(iOS)
        OrbitLiveActivity()
        #endif
    }
}
