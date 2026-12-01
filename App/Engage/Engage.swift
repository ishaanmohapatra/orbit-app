import SwiftUI
import SwiftData

// MARK: - Progress: XP, levels, streaks, badges

struct Badge: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let tint: Color

    static let all: [Badge] = [
        Badge(id: "first", title: "First win", detail: "Finish your first assignment in Orbit", symbol: "flag.checkered", tint: .green),
        Badge(id: "clean", title: "Clean slate", detail: "Zero missing assignments", symbol: "sparkles", tint: .mint),
        Badge(id: "streak3", title: "On a roll", detail: "3-day streak", symbol: "flame", tint: .orange),
        Badge(id: "streak7", title: "Unstoppable", detail: "7-day streak", symbol: "flame.fill", tint: .red),
        Badge(id: "streak14", title: "Legend", detail: "14-day streak", symbol: "crown.fill", tint: .yellow),
        Badge(id: "early", title: "Early bird", detail: "Finish 5 things a day or more early", symbol: "sunrise.fill", tint: .pink),
        Badge(id: "comeback", title: "Comeback", detail: "Clear 3 missing assignments", symbol: "arrow.uturn.up.circle.fill", tint: .purple),
        Badge(id: "focus", title: "Deep focus", detail: "Complete 5 focus sessions", symbol: "timer", tint: .blue),
        Badge(id: "ten", title: "Double digits", detail: "Finish 10 assignments", symbol: "10.circle.fill", tint: .teal),
        Badge(id: "fifty", title: "Machine", detail: "Finish 50 assignments", symbol: "bolt.circle.fill", tint: .indigo)
    ]
}

@MainActor
final class ProgressStore: ObservableObject {
    static let shared = ProgressStore()
    private var d: UserDefaults { UserDefaults(suiteName: OrbitSnapshot.appGroup) ?? .standard }

    @Published private(set) var xp: Int = 0
    @Published private(set) var streak: Int = 0
    @Published private(set) var bestStreak: Int = 0
    @Published private(set) var badges: Set<String> = []
    @Published private(set) var completedCount = 0

    init() { load() }

    private func load() {
        xp = d.integer(forKey: "xp")
        streak = d.integer(forKey: "streak")
        bestStreak = d.integer(forKey: "bestStreak")
        completedCount = d.integer(forKey: "completedCount")
        badges = Set(d.stringArray(forKey: "badges") ?? [])
        refreshStreak()
    }

    private func save() {
        d.set(xp, forKey: "xp"); d.set(streak, forKey: "streak"); d.set(bestStreak, forKey: "bestStreak")
        d.set(completedCount, forKey: "completedCount"); d.set(Array(badges), forKey: "badges")
    }

    // Levels grow gently: 100, 150, 200 … XP per level.
    var level: Int { levelFor(xp).0 }
    var levelProgress: Double { let (_, into, need) = levelFor(xp); return Double(into) / Double(need) }
    var xpToNext: Int { let (_, into, need) = levelFor(xp); return need - into }
    private func levelFor(_ x: Int) -> (Int, Int, Int) {
        var lvl = 1, rest = x, need = 100
        while rest >= need { rest -= need; lvl += 1; need += 50 }
        return (lvl, rest, need)
    }
    var levelTitle: String {
        switch level {
        case 1: return "Launch"
        case 2: return "Liftoff"
        case 3: return "In orbit"
        case 4: return "Navigator"
        case 5: return "Commander"
        case 6...8: return "Starship"
        default: return "Galaxy brain"
        }
    }

    private var lastActiveDay: Date? { d.object(forKey: "lastActiveDay") as? Date }

    /// Streak = consecutive days with at least one finished item.
    private func refreshStreak() {
        guard let last = lastActiveDay else { streak = 0; return }
        let cal = Calendar.current
        let gap = cal.dateComponents([.day], from: cal.startOfDay(for: last), to: cal.startOfDay(for: Date())).day ?? 0
        if gap > 1 { streak = 0; save() }
    }

    struct Reward { let xp: Int; let message: String; let leveledUp: Bool; let newBadges: [Badge] }

    func complete(_ a: Assignment, missingLeft: Int) -> Reward {
        let cal = Calendar.current
        let levelBefore = level
        var gained = 10
        var reason = "Done."
        let wasMissing = a.isMissing || (a.due.map { $0 < (a.doneAt ?? Date()) } ?? false)
        if wasMissing { gained += 25; reason = "Missing work cleared." ; d.set(d.integer(forKey: "comebacks") + 1, forKey: "comebacks") }
        else if let due = a.due, due.timeIntervalSince(a.doneAt ?? Date()) > 86400 { gained += 15; reason = "Done a day early."; d.set(d.integer(forKey: "earlies") + 1, forKey: "earlies") }
        else if let due = a.due, due > (a.doneAt ?? Date()) { gained += 5; reason = "On time." }
        if a.kind == .test { gained += 10 }

        // streak
        let today = cal.startOfDay(for: Date())
        if let last = lastActiveDay {
            let gap = cal.dateComponents([.day], from: cal.startOfDay(for: last), to: today).day ?? 0
            if gap == 1 { streak += 1 } else if gap > 1 { streak = 1 } else if streak == 0 { streak = 1 }
        } else { streak = 1 }
        d.set(today, forKey: "lastActiveDay")
        bestStreak = max(bestStreak, streak)
        if streak >= 2 { gained += min(streak, 10) }

        xp += gained
        completedCount += 1
        let earned = checkBadges(missingLeft: missingLeft)
        save()
        return Reward(xp: gained, message: Encourage.line(reason: reason, streak: streak, missingLeft: missingLeft), leveledUp: level > levelBefore, newBadges: earned)
    }

    func focusCompleted(minutes: Int) -> Reward {
        let before = level
        let gained = max(5, minutes / 2)
        xp += gained
        d.set(d.integer(forKey: "focusSessions") + 1, forKey: "focusSessions")
        let earned = checkBadges(missingLeft: nil)
        save()
        return Reward(xp: gained, message: "\(minutes) focused minutes in the bank.", leveledUp: level > before, newBadges: earned)
    }

    func noteMissing(_ count: Int) {
        if count == 0 && completedCount > 0 { _ = checkBadges(missingLeft: 0); save() }
    }

    private func checkBadges(missingLeft: Int?) -> [Badge] {
        var new: [String] = []
        func award(_ id: String, _ cond: Bool) { if cond && !badges.contains(id) { badges.insert(id); new.append(id) } }
        award("first", completedCount >= 1)
        award("ten", completedCount >= 10)
        award("fifty", completedCount >= 50)
        award("streak3", streak >= 3)
        award("streak7", streak >= 7)
        award("streak14", streak >= 14)
        award("early", d.integer(forKey: "earlies") >= 5)
        award("comeback", d.integer(forKey: "comebacks") >= 3)
        award("focus", d.integer(forKey: "focusSessions") >= 5)
        if let m = missingLeft { award("clean", m == 0 && completedCount > 0) }
        return Badge.all.filter { new.contains($0.id) }
    }
}

// MARK: - Encouragement

enum Encourage {
    static func line(reason: String, streak: Int, missingLeft: Int) -> String {
        let cheers = ["Nice work!", "Crushed it.", "That's how it's done.", "One less thing.", "Momentum!", "Clean.", "Look at you go.", "Future you says thanks."]
        var s = "\(cheers.randomElement()!) \(reason)"
        if missingLeft == 0 { s += " Nothing missing. 🎯" }
        else if missingLeft <= 2 { s += " Only \(missingLeft) missing left." }
        if streak >= 2 { s += " \(streak)-day streak 🔥" }
        return s
    }

    static func greetingSubline(missing: Int, dueToday: Int, streak: Int) -> String {
        if missing == 0 && dueToday == 0 { return streak > 1 ? "All clear, and a \(streak)-day streak. Get ahead or take a breather." : "All clear. A great day to get ahead." }
        if missing == 0 { return dueToday == 1 ? "Just one thing due today. You've got this." : "\(dueToday) due today. One at a time." }
        if missing == 1 { return "One missing assignment. Knock it out and you're clean." }
        return "\(missing) missing. Start with the first one; every one you clear counts."
    }
}

// MARK: - Celebration overlay

@MainActor
final class Celebration: ObservableObject {
    static let shared = Celebration()
    @Published var reward: ProgressStore.Reward?
    @Published var burst = 0

    func show(_ r: ProgressStore.Reward) {
        reward = r
        burst += 1
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: r.leveledUp || !r.newBadges.isEmpty ? 4_200_000_000 : 2_600_000_000)
            if self.reward?.message == r.message { withAnimation(.easeOut) { self.reward = nil } }
        }
    }
}

struct CelebrationOverlay: View {
    @ObservedObject var c = Celebration.shared
    @ObservedObject var progress = ProgressStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            if !reduceMotion { ConfettiView(trigger: c.burst).allowsHitTesting(false) }
            if let r = c.reward {
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        Text("+\(r.xp) XP").font(.system(size: 17, weight: .heavy, design: .rounded))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(.white.opacity(0.22)))
                        Text(r.message).font(.subheadline.weight(.semibold)).lineLimit(3)
                    }
                    if r.leveledUp {
                        Label("Level \(progress.level): \(progress.levelTitle)", systemImage: "star.circle.fill").font(.headline)
                    }
                    ForEach(r.newBadges) { b in
                        Label("Badge unlocked: \(b.title)", systemImage: b.symbol).font(.subheadline.weight(.bold))
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.1, green: 0.7, blue: 0.45), Color(red: 0.05, green: 0.5, blue: 0.75)], startPoint: .leading, endPoint: .trailing))
                        .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
                )
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .onTapGesture { withAnimation { c.reward = nil } }
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.75), value: c.reward?.message)
    }
}

/// Lightweight confetti burst drawn with Canvas.
struct ConfettiView: View {
    let trigger: Int
    @State private var start: Date?
    private struct Piece { let x: Double; let vx: Double; let vy: Double; let spin: Double; let color: Color; let size: Double }
    @State private var pieces: [Piece] = []
    private let colors: [Color] = [Orbit.signal, .pink, .yellow, .green, .blue, .purple, .mint]

    var body: some View {
        TimelineView(.animation(paused: start == nil)) { tl in
            Canvas { ctx, size in
                guard let s = start else { return }
                let t = tl.date.timeIntervalSince(s)
                guard t < 2.6 else { return }
                for p in pieces {
                    let x = p.x * size.width + p.vx * t * 60
                    let y = -20 + p.vy * t * 90 + 260 * t * t
                    let r = CGRect(x: x, y: y, width: p.size, height: p.size * 0.55)
                    ctx.drawLayer { l in
                        l.translateBy(x: r.midX, y: r.midY)
                        l.rotate(by: .radians(p.spin * t))
                        l.fill(Path(roundedRect: CGRect(x: -r.width / 2, y: -r.height / 2, width: r.width, height: r.height), cornerRadius: 1.5),
                               with: .color(p.color.opacity(max(0, 1 - t / 2.6))))
                    }
                }
            }
        }
        .ignoresSafeArea()
        .onChange(of: trigger) { _, _ in
            pieces = (0..<90).map { _ in
                Piece(x: .random(in: 0.05...0.95), vx: .random(in: -2...2), vy: .random(in: 1.5...4.5),
                      spin: .random(in: -9...9), color: colors.randomElement()!, size: .random(in: 7...12))
            }
            start = Date()
            Task { try? await Task.sleep(nanoseconds: 2_700_000_000); start = nil }
        }
    }
}

// MARK: - Level chip & badges

struct LevelChip: View {
    @ObservedObject var p = ProgressStore.shared
    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.1), lineWidth: 3)
                Circle().trim(from: 0, to: p.levelProgress).stroke(Orbit.signal, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                Text("\(p.level)").font(.system(size: 12, weight: .heavy, design: .rounded))
            }
            .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 0) {
                Text(p.levelTitle).font(.caption.weight(.bold))
                Text("\(p.xpToNext) XP to next").font(.caption2).foregroundStyle(.secondary)
            }
            if p.streak > 0 {
                Label("\(p.streak)", systemImage: "flame.fill").font(.caption.weight(.bold)).foregroundStyle(.orange)
                    .symbolEffect(.bounce, value: p.streak)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
    }
}

struct BadgesView: View {
    @ObservedObject var p = ProgressStore.shared
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 16) {
                    ZStack {
                        Circle().stroke(Color.primary.opacity(0.08), lineWidth: 10)
                        Circle().trim(from: 0, to: p.levelProgress).stroke(AngularGradient(colors: [Orbit.signal, .pink, Orbit.signal], center: .center), style: StrokeStyle(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90))
                        VStack(spacing: 0) {
                            Text("\(p.level)").font(.system(size: 34, weight: .heavy, design: .rounded))
                            Text("level").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 110, height: 110)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(p.levelTitle).font(.title2.weight(.bold))
                        Text("\(p.xp) XP · \(p.xpToNext) to next level").foregroundStyle(.secondary)
                        Label("Streak \(p.streak) · best \(p.bestStreak)", systemImage: "flame.fill").foregroundStyle(.orange).font(.subheadline.weight(.semibold))
                        Text("\(p.completedCount) finished in Orbit").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Text("Badges").font(.title3.weight(.bold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    ForEach(Badge.all) { b in
                        let got = p.badges.contains(b.id)
                        VStack(spacing: 8) {
                            Image(systemName: b.symbol).font(.system(size: 30)).foregroundStyle(got ? b.tint : .secondary)
                                .frame(width: 60, height: 60)
                                .background(Circle().fill(got ? b.tint.opacity(0.15) : Color.primary.opacity(0.05)))
                            Text(b.title).font(.subheadline.weight(.bold))
                            Text(b.detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                        .padding(14).frame(maxWidth: .infinity)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .opacity(got ? 1 : 0.55)
                    }
                }
            }
            .padding(16)
        }
        .background(OrbitBackground())
        .navigationTitle("Progress")
    }
}

// MARK: - Insights helpers

enum Insights {
    static let headsUpWords = ["test", "quiz", "exam", "due", "moved", "postponed", "extended", "deadline", "bring", "reminder", "tomorrow", "project", "presentation", "no class", "change", "cancel"]

    /// Recent teacher posts that probably change what the student should do.
    static func headsUp(_ all: [Assignment]) -> [Assignment] {
        let since = Date().addingTimeInterval(-7 * 86400)
        return all.filter { $0.kind.isFeed && ($0.postedAt ?? $0.firstSeenAt) > since }
            .filter { a in let t = (a.body ?? a.title).lowercased(); return headsUpWords.contains { t.contains($0) } }
            .sorted { ($0.postedAt ?? $0.firstSeenAt) > ($1.postedAt ?? $1.firstSeenAt) }
    }

    static func keyword(in a: Assignment) -> String {
        let t = (a.body ?? a.title).lowercased()
        for (k, label) in [("test", "Test"), ("quiz", "Quiz"), ("exam", "Exam"), ("moved", "Date change"), ("postponed", "Postponed"), ("extended", "Extended"), ("cancel", "Cancelled"), ("bring", "Bring"), ("project", "Project"), ("due", "Due date")] where t.contains(k) { return label }
        return "Heads up"
    }

    /// Items per day for the next 14 days (work + events).
    static func workload(_ all: [Assignment]) -> [(Date, Int, Bool)] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<14).map { i in
            let day = cal.date(byAdding: .day, value: i, to: today)!
            let items = all.filter { ($0.isWork || $0.kind == .event) && !$0.isDone && $0.due.map { cal.isDate($0, inSameDayAs: day) } == true }
            return (day, items.count, items.contains { $0.kind == .test })
        }
    }
}
