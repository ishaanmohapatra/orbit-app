import SwiftUI
import SwiftData
#if os(iOS)
import BackgroundTasks
#endif

@main
struct OrbitApp: App {
    @Environment(\.scenePhase) private var phase
    @StateObject private var sync = SyncEngine.shared
    @StateObject private var router = AppRouter.shared

    static var refreshID: String { (Bundle.main.bundleIdentifier ?? "com.mohapatra.orbit") + ".refresh" }

    init() {
        NotificationScheduler.shared.configure()
    }

    var body: some Scene {
        WindowGroup {
            DashboardView()
                .environmentObject(sync)
                .environmentObject(router)
                .task {
                    _ = await NotificationScheduler.shared.requestAuthorization()
                    await sync.syncAll()
                    #if os(macOS)
                    // The Mac keeps running from the menu bar: re-read Schoology every 20 minutes.
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 20 * 60 * 1_000_000_000)
                        await sync.syncAll()
                    }
                    #endif
                }
                #if os(macOS)
                .frame(minWidth: 760, minHeight: 600)
                #endif
        }
        .modelContainer(Persistence.shared)
        .onChange(of: phase) { _, newPhase in
            switch newPhase {
            case .active: Task { await sync.syncAll() }
            case .background:
                #if os(iOS)
                Self.scheduleRefresh()
                #endif
                Task { await sync.afterChange() }
            default: break
            }
        }
        #if os(macOS)
        .defaultSize(width: 1100, height: 780)
        .commands {
            CommandGroup(after: .newItem) {
                Button("New Assignment…") { router.showAdd = true }.keyboardShortcut("n")
                Button("Sync Now") { Task { await sync.syncAll() } }.keyboardShortcut("r")
            }
        }
        #endif
        #if os(iOS)
        .backgroundTask(.appRefresh(OrbitApp.refreshID)) {
            OrbitApp.scheduleRefresh()
            await SyncEngine.shared.syncAll(light: true)
        }
        #endif

        #if os(macOS)
        MenuBarExtra {
            MenuBarContent().modelContainer(Persistence.shared).environmentObject(sync)
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)

        Settings {
            ConnectionsView().environmentObject(sync).frame(width: 520, height: 560)
        }
        #endif
    }

    #if os(iOS)
    static func scheduleRefresh() {
        let req = BGAppRefreshTaskRequest(identifier: refreshID)
        req.earliestBeginDate = Date().addingTimeInterval(30 * 60)
        try? BGTaskScheduler.shared.submit(req)
    }
    #endif
}
