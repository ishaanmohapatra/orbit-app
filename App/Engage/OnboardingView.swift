import SwiftUI

/// First-launch welcome: what Orbit does, connect Schoology, reminders, AI.
struct OnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var sync: SyncEngine
    @AppStorage("onboarded") private var onboarded = false
    @State private var page = 0
    @State private var showSignIn = false
    @State private var notificationsOn = false
    @State private var nag = NotificationScheduler.shared.nagHours
    @StateObject private var ai = OrbitAI.shared

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                welcome.tag(0)
                connect.tag(1)
                reminders.tag(2)
                brain.tag(3)
            }
            #if os(iOS)
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            #endif
            .animation(.easeInOut, value: page)

            Button {
                if page < 3 { withAnimation { page += 1 } } else { onboarded = true; dismiss() }
            } label: {
                Text(page < 3 ? "Continue" : "Let's go").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).tint(Orbit.signal)
            .padding(.horizontal, 24).padding(.bottom, 24)
        }
        .background(OrbitBackground())
        .sheet(isPresented: $showSignIn) { SchoologySignInView().environmentObject(sync) }
        .interactiveDismissDisabled()
    }

    private func pageLayout<Art: View, Extra: View>(_ title: String, _ text: String, @ViewBuilder art: () -> Art, @ViewBuilder extra: () -> Extra) -> some View {
        VStack(spacing: 22) {
            Spacer()
            art().frame(height: 220)
            Text(title).font(.system(size: 30, weight: .bold, design: .rounded)).multilineTextAlignment(.center)
            Text(text).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 12)
            extra()
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private var welcome: some View {
        pageLayout("Welcome to Orbit", "Everything from Schoology in one place: what's due, what's missing, what your teachers said, plus reminders that keep you on track.") {
            TimelineView(.animation) { tl in
                let t = tl.date.timeIntervalSinceReferenceDate
                RadarView(items: OrbitSnapshot.preview.items, showLabels: false,
                          sweepAngle: .radians((t / 6).truncatingRemainder(dividingBy: 1) * 2 * .pi))
            }
        } extra: { EmptyView() }
    }

    private var connect: some View {
        pageLayout("Connect Schoology", "Sign in once with your Piscataway account. Orbit reads your assignments, tests, updates and grades. Your password goes only to Schoology.") {
            Image(systemName: "link.circle.fill").font(.system(size: 120)).foregroundStyle(LinearGradient(colors: [.blue, .purple], startPoint: .top, endPoint: .bottom))
                .symbolEffect(.pulse)
        } extra: {
            Button { showSignIn = true } label: {
                Label(sync.defaults.string(forKey: SyncEngine.schoologyStatusKey) == "ok" ? "Connected ✓" : "Sign in to Schoology", systemImage: "person.crop.circle.badge.checkmark")
                    .frame(maxWidth: 280)
            }
            .buttonStyle(.bordered).controlSize(.large)
        }
    }

    private var reminders: some View {
        pageLayout("Never miss a deadline", "Alerts a day, 3 hours and 1 hour before each deadline. While something's missing, Orbit keeps nudging until it's done.") {
            Image(systemName: "bell.badge.fill").font(.system(size: 120)).foregroundStyle(Orbit.signal, .primary)
                .symbolEffect(.bounce, value: notificationsOn)
        } extra: {
            VStack(spacing: 12) {
                Button {
                    Task { notificationsOn = await NotificationScheduler.shared.requestAuthorization() }
                } label: { Label(notificationsOn ? "Reminders on ✓" : "Turn on reminders", systemImage: "bell").frame(maxWidth: 280) }
                    .buttonStyle(.bordered).controlSize(.large)
                Picker("Missing-work nag", selection: $nag) {
                    Text("Every hour").tag(1); Text("Every 2 h").tag(2); Text("Every 4 h").tag(4); Text("Off").tag(0)
                }
                .pickerStyle(.segmented).frame(maxWidth: 360)
                .onChange(of: nag) { _, v in NotificationScheduler.shared.nagHours = v }
            }
        }
    }

    private var brain: some View {
        pageLayout("Meet Orbit AI", "Ask what to do tonight, get a study plan, or have a teacher's post explained. Finish work to earn XP, build streaks and unlock badges.") {
            ZStack {
                Circle().fill(LinearGradient(colors: [.purple, Orbit.signal], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 170, height: 170)
                Image(systemName: "sparkles").font(.system(size: 80, weight: .semibold)).foregroundStyle(.white).symbolEffect(.pulse)
            }
        } extra: {
            Text("AI engine: \(ai.activeEngine.label)").font(.footnote).foregroundStyle(.secondary)
        }
    }
}
