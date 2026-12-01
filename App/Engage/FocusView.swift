import SwiftUI
import SwiftData
import UserNotifications

/// Pomodoro-style focus timer for one assignment.
struct FocusView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    let item: Assignment?

    @State private var minutes = 25
    @State private var endsAt: Date?
    @State private var pausedLeft: TimeInterval?
    @State private var finished = false
    @State private var tick = 0

    private var total: TimeInterval { TimeInterval(minutes * 60) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 26) {
                if let a = item {
                    VStack(spacing: 6) {
                        Text("Focusing on").font(.subheadline).foregroundStyle(.secondary)
                        Text(a.title).font(.title3.weight(.bold)).multilineTextAlignment(.center)
                        Text(a.course).font(.subheadline).foregroundStyle(Orbit.color(for: a.course))
                    }
                    .padding(.horizontal)
                }
                TimelineView(.periodic(from: .now, by: 0.5)) { tl in
                    let left = remaining(at: tl.date)
                    ZStack {
                        Circle().stroke(Color.primary.opacity(0.08), lineWidth: 18)
                        Circle().trim(from: 0, to: 1 - left / total)
                            .stroke(AngularGradient(colors: [Orbit.signal, .pink, .purple, Orbit.signal], center: .center), style: StrokeStyle(lineWidth: 18, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.5), value: left)
                        VStack(spacing: 4) {
                            Text(format(left)).font(.system(size: 60, weight: .light, design: .rounded)).monospacedDigit()
                                .contentTransition(.numericText())
                            Text(endsAt == nil ? (pausedLeft == nil ? "ready" : "paused") : "focus").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 270, height: 270)
                    .onChange(of: left <= 0 && endsAt != nil) { _, done in if done { complete() } }
                }
                if endsAt == nil && pausedLeft == nil && !finished {
                    Picker("Length", selection: $minutes) {
                        Text("15 min").tag(15); Text("25 min").tag(25); Text("45 min").tag(45); Text("60 min").tag(60)
                    }
                    .pickerStyle(.segmented).frame(maxWidth: 360)
                }
                if finished {
                    VStack(spacing: 10) {
                        Text("Session complete 🎉").font(.title2.weight(.bold))
                        if let a = item, !a.isDone {
                            Button { a.setDone(true); try? ctx.save(); dismiss() } label: { Label("Mark it done", systemImage: "checkmark").frame(maxWidth: 260) }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                        }
                        Button("Another round") { finished = false; start() }.buttonStyle(.bordered)
                    }
                } else {
                    HStack(spacing: 14) {
                        if endsAt != nil {
                            Button { pause() } label: { Label("Pause", systemImage: "pause.fill").frame(width: 120) }.buttonStyle(.bordered).controlSize(.large)
                        } else {
                            Button { start() } label: { Label(pausedLeft == nil ? "Start" : "Resume", systemImage: "play.fill").frame(width: 120) }
                                .buttonStyle(.borderedProminent).controlSize(.large)
                        }
                        if endsAt != nil || pausedLeft != nil {
                            Button(role: .destructive) { stop() } label: { Label("End", systemImage: "stop.fill").frame(width: 90) }.buttonStyle(.bordered).controlSize(.large)
                        }
                    }
                }
                Text("Phone face down, one tab open, go. Orbit pings you when time's up.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(OrbitBackground())
            .navigationTitle("Focus")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { stop(); dismiss() } } }
            .sensoryFeedback(.success, trigger: tick)
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 620)
        #endif
    }

    private func remaining(at d: Date) -> TimeInterval {
        if let e = endsAt { return max(0, e.timeIntervalSince(d)) }
        return pausedLeft ?? total
    }

    private func format(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.up)); return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func start() {
        let left = pausedLeft ?? total
        endsAt = Date().addingTimeInterval(left)
        pausedLeft = nil
        let c = UNMutableNotificationContent()
        c.title = "Focus session done"
        c.body = item.map { "Nice work on \($0.title). Take a 5-minute break." } ?? "Take a 5-minute break."
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "orbit.focus", content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: left, repeats: false)))
    }

    private func pause() {
        if let e = endsAt { pausedLeft = max(0, e.timeIntervalSinceNow) }
        endsAt = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["orbit.focus"])
    }

    private func stop() {
        endsAt = nil; pausedLeft = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["orbit.focus"])
    }

    private func complete() {
        guard !finished else { return }
        endsAt = nil; pausedLeft = nil; finished = true; tick += 1
        Celebration.shared.show(ProgressStore.shared.focusCompleted(minutes: minutes))
    }
}
