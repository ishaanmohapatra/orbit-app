import SwiftUI
import SwiftData
import EventKit

/// "Plan my evening": lays out study blocks for missing and upcoming work
/// and can put them on the Calendar.
struct PlannerView: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var all: [Assignment]
    @State private var startHour = 16
    @State private var blocks: [Block] = []
    @State private var status: String?
    @State private var aiTip: String?

    struct Block: Identifiable {
        let id = UUID()
        var item: Assignment
        var start: Date
        var minutes: Int
        var include = true
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Stepper("Start at \(hourLabel(startHour))", value: $startHour, in: 6...22)
                        .onChange(of: startHour) { _, _ in build() }
                } footer: { Text("Missing work first, then the nearest deadlines. Tests get longer blocks, with a 10-minute break between blocks.") }

                Section("Your plan") {
                    if blocks.isEmpty { Text("Nothing to plan. You're clear! 🎉").foregroundStyle(.secondary) }
                    ForEach($blocks) { $b in
                        HStack(spacing: 12) {
                            VStack(alignment: .trailing, spacing: 0) {
                                Text(b.start.formatted(date: .omitted, time: .shortened)).font(.subheadline.weight(.bold)).monospacedDigit()
                                Text("\(b.minutes) min").font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(width: 72, alignment: .trailing)
                            RoundedRectangle(cornerRadius: 2).fill(Orbit.color(for: b.item.course)).frame(width: 4)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(b.item.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                HStack(spacing: 6) {
                                    Text(b.item.course).lineLimit(1)
                                    if b.item.isLate { Tag(text: "Missing", tint: Orbit.late) }
                                    if b.item.kind == .test { Tag(text: "Test", tint: .purple) }
                                }
                                .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $b.include).labelsHidden()
                        }
                    }
                }
                if let tip = aiTip {
                    Section("Orbit's tip") { Text(tip).font(.callout) }
                }
                if let s = status { Section { Text(s).foregroundStyle(.secondary) } }
            }
            .navigationTitle("Plan my evening")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add to Calendar") { Task { await addToCalendar() } }.disabled(!blocks.contains { $0.include })
                }
            }
            .onAppear {
                startHour = max(Calendar.current.component(.hour, from: Date()) + 1, 15)
                if startHour > 22 { startHour = 22 }
                build()
            }
            .task {
                let t = await OrbitAI.shared.summarizeTip()
                aiTip = t
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 560)
        #endif
    }

    private func hourLabel(_ h: Int) -> String {
        Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date())!.formatted(date: .omitted, time: .shortened)
    }

    private func build() {
        let work = all.filter { $0.isWork && !$0.isDone }.sorted { $0.priority > $1.priority }
        var t = Calendar.current.date(bySettingHour: startHour, minute: 0, second: 0, of: Date()) ?? Date()
        if t < Date() { t = Date().addingTimeInterval(5 * 60) }
        var out: [Block] = []
        for a in work.prefix(6) {
            let mins = a.kind == .test ? 45 : a.isLate ? 40 : 30
            out.append(Block(item: a, start: t, minutes: mins))
            t = t.addingTimeInterval(Double(mins + 10) * 60)
            if Calendar.current.component(.hour, from: t) >= 23 { break }
        }
        blocks = out
    }

    private func addToCalendar() async {
        let store = EKEventStore()
        do {
            let ok = try await store.requestWriteOnlyAccessToEvents()
            guard ok, let cal = store.defaultCalendarForNewEvents else { status = "Calendar access was not allowed. Turn it on in Settings › Orbit."; return }
            var n = 0
            for b in blocks where b.include {
                let e = EKEvent(eventStore: store)
                e.title = "📚 \(b.item.title)"
                e.notes = "\(b.item.course) · planned by Orbit"
                e.startDate = b.start
                e.endDate = b.start.addingTimeInterval(Double(b.minutes) * 60)
                e.calendar = cal
                e.addAlarm(EKAlarm(relativeOffset: -5 * 60))
                if let u = b.item.url { e.url = u }
                try store.save(e, span: .thisEvent, commit: false)
                n += 1
            }
            try store.commit()
            status = "Added \(n) study blocks to your Calendar, each with a 5-minute heads-up."
        } catch {
            status = "Couldn't add to Calendar: \(error.localizedDescription)"
        }
    }
}
