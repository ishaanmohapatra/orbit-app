import SwiftUI
import SwiftData

enum OrbitTab: String, CaseIterable, Identifiable, Hashable {
    case today = "Today", work = "Work", updates = "Updates", ask = "Ask Orbit", classes = "Classes"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .today: return "sun.max"
        case .work: return "checklist"
        case .updates: return "megaphone"
        case .ask: return "sparkles"
        case .classes: return "square.grid.2x2"
        }
    }
}

/// App shell: tabs on iPhone, sidebar on Mac and iPad.
struct RootView: View {
    @EnvironmentObject private var sync: SyncEngine
    @EnvironmentObject private var router: AppRouter
    @Query private var all: [Assignment]
    @State private var tab: OrbitTab = .today
    @State private var showSettings = false
    @State private var showSignIn = false
    @State private var detail: Assignment?
    @State private var knownDone: Set<String> = []
    @State private var primed = false
    @AppStorage("onboarded") private var onboarded = false
    @State private var showOnboarding = false

    private var missingCount: Int { all.filter(\.isLate).count }
    private var unread: Int { all.filter { $0.kind.isFeed && !$0.isRead }.count }

    var body: some View {
        content
            .tint(Orbit.signal)
            .overlay(alignment: .top) { CelebrationOverlay() }
            .sheet(isPresented: $router.showPlanner) { PlannerView() }
            .sheet(isPresented: $router.showFocus) { FocusView(item: all.first { $0.externalID == router.focusID }) }
            #if os(iOS)
            .fullScreenCover(isPresented: $showOnboarding) { OnboardingView().environmentObject(sync) }
            #else
            .sheet(isPresented: $showOnboarding) { OnboardingView().environmentObject(sync).frame(width: 560, height: 680) }
            #endif
            .sheet(item: $detail) { a in ItemDetailView(item: a).environmentObject(sync) }
            .sheet(isPresented: $router.showAdd) { EditAssignmentView(assignment: nil) }
            .sheet(isPresented: $showSignIn) { SchoologySignInView().environmentObject(sync) }
            .sheet(isPresented: $showSettings) {
                NavigationStack { ConnectionsView().environmentObject(sync) }
                    #if os(macOS)
                    .frame(width: 580, height: 720)
                    #endif
            }
            .onChange(of: router.selectedID) { _, id in
                guard let id else { return }
                if let a = all.first(where: { $0.externalID == id }) { detail = a }
                router.selectedID = nil
            }
            .onChange(of: router.showSettings) { _, v in if v { showSettings = true; router.showSettings = false } }
            .onChange(of: router.showSignIn) { _, v in if v { showSignIn = true; router.showSignIn = false } }
            .onChange(of: all.map(\.updatedAt)) { _, _ in
                rewardNewlyDone()
                Task { await sync.afterChange() }
            }
            .task {
                knownDone = Set(all.filter(\.isDone).map(\.externalID)); primed = true
                if !onboarded { showOnboarding = true; return }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if (sync.defaults.string(forKey: SyncEngine.schoologyStatusKey) ?? "") != "ok" && all.isEmpty { showSignIn = true }
            }
    }

    /// Awards XP and celebrates whenever something gets checked off, wherever it happened.
    private func rewardNewlyDone() {
        guard primed else { return }
        let doneNow = all.filter(\.isDone)
        let fresh = doneNow.filter { !knownDone.contains($0.externalID) && ($0.doneAt.map { Date().timeIntervalSince($0) < 15 } ?? false) }
        knownDone = Set(doneNow.map(\.externalID))
        guard !fresh.isEmpty else { return }
        let missingLeft = all.filter(\.isLate).count
        var last: ProgressStore.Reward?
        var total = 0
        for a in fresh { let r = ProgressStore.shared.complete(a, missingLeft: missingLeft); total += r.xp; last = r }
        if let r = last {
            Celebration.shared.show(ProgressStore.Reward(xp: total, message: r.message, leveledUp: r.leveledUp, newBadges: r.newBadges))
        }
    }

    @ViewBuilder private var content: some View {
        #if os(macOS)
        NavigationSplitView {
            List(OrbitTab.allCases, selection: Binding(get: { tab }, set: { if let t = $0 { tab = t } })) { t in
                Label(t.rawValue, systemImage: t.symbol)
                    .badge(t == .work ? missingCount : t == .updates ? unread : 0)
                    .tag(t)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) {
                Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                    .buttonStyle(.borderless).padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }
        } detail: {
            NavigationStack { screen(tab) }
        }
        #else
        TabView(selection: $tab) {
            ForEach(OrbitTab.allCases) { t in
                NavigationStack { screen(t) }
                    .tabItem { Label(t.rawValue, systemImage: t.symbol) }
                    .badge(t == .work ? missingCount : t == .updates ? unread : 0)
                    .tag(t)
            }
        }
        #endif
    }

    @ViewBuilder private func screen(_ t: OrbitTab) -> some View {
        switch t {
        case .today: TodayView(open: { detail = $0 }, go: { tab = $0 }, settings: { showSettings = true })
        case .work: WorkView(open: { detail = $0 })
        case .updates: UpdatesView(open: { detail = $0 })
        case .ask: AskView()
        case .classes: ClassesView(open: { detail = $0 })
        }
    }
}

/// Toolbar shared by all screens.
struct OrbitToolbar: ToolbarContent {
    @ObservedObject var sync = SyncEngine.shared
    @ObservedObject var router = AppRouter.shared
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { Task { await sync.syncAll() } } label: {
                if sync.isSyncing { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.triangle.2.circlepath") }
            }
            .accessibilityLabel("Sync")
            .disabled(sync.isSyncing)
            Button { router.showAdd = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add assignment")
            Button { router.showSettings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Settings")
        }
    }
}

/// Status pill shown at the bottom while syncing or after an error.
struct SyncStatusPill: View {
    @ObservedObject var sync = SyncEngine.shared
    @ObservedObject var router = AppRouter.shared
    var body: some View {
        if sync.isSyncing || sync.lastError != nil {
            HStack(spacing: 8) {
                if sync.isSyncing { ProgressView().controlSize(.small) }
                else { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Orbit.signal) }
                Text(sync.isSyncing ? (sync.status.isEmpty ? "Reading Schoology…" : sync.status) : (sync.lastError ?? ""))
                    .font(.footnote).lineLimit(2)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .padding(.bottom, 8)
            .onTapGesture { if sync.lastError != nil { router.showSignIn = true } }
        }
    }
}
