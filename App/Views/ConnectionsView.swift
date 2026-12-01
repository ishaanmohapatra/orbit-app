import SwiftUI
import UserNotifications
#if os(iOS)
import UIKit
#else
import AppKit
#endif

struct ConnectionsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var sync: SyncEngine
    @State private var showSchoology = false
    @State private var showGenesis = false
    @State private var feed = ""
    @State private var notifStatus: UNAuthorizationStatus = .notDetermined
    @State private var nagHours = NotificationScheduler.shared.nagHours
    @State private var announceUpdates = NotificationScheduler.shared.announceUpdates
    @State private var copied = false
    @AppStorage("liveActivityOn") private var liveOn = true
    @StateObject private var updater = UpdateChecker.shared
    @StateObject private var ai = OrbitAI.shared
    @State private var apiKey = ""
    @State private var keySaved = false
    @Environment(\.openURL) private var openURL

    private var store: UserDefaults { sync.defaults }

    var body: some View {
        Form {
            Section {
                LabeledContent("Installed", value: "\(updater.currentVersion) (build \(updater.currentBuild))")
                if let r = updater.available {
                    LabeledContent("Available", value: "\(r.version) (build \(r.build))")
                    if !r.notes.isEmpty { Text(r.notes).font(.footnote).foregroundStyle(.secondary) }
                    Button { if let u = updater.sideStoreInstall { openURL(u) } } label: { Label("Install update with SideStore", systemImage: "arrow.down.circle.fill") }
                    Button { if let u = updater.altStoreInstall { openURL(u) } } label: { Label("Install update with AltStore", systemImage: "arrow.down.circle") }
                    Link(destination: updater.directDownload) { Label("Download the IPA", systemImage: "square.and.arrow.down") }
                } else {
                    LabeledContent("Status", value: updater.checking ? "Checking…" : updater.error ?? "Up to date")
                }
                Button { Task { await updater.check() } } label: { Label("Check for updates", systemImage: "arrow.clockwise") }
                Button { if let u = updater.sideStoreAddSource { openURL(u) } } label: { Label("Add Orbit to SideStore (auto-updates)", systemImage: "plus.app") }
                Button { if let u = updater.altStoreAddSource { openURL(u) } } label: { Label("Add Orbit to AltStore", systemImage: "plus.app") }
            } header: { Text("Updates") } footer: {
                Text("Once Orbit's source is added in SideStore, every new version shows up in SideStore and installs on the phone, with no computer. Fixes to the Schoology reader and filters download automatically on every sync.")
            }

            Section {
                Picker("Engine", selection: Binding(get: { ai.engine }, set: { ai.engine = $0 })) {
                    ForEach(OrbitAI.Engine.allCases) { e in Text(e.label).tag(e) }
                }
                LabeledContent("Apple Intelligence", value: ai.appleStatus)
                LabeledContent("Using now", value: ai.activeEngine.label)
                SecureField(ai.hasClaudeKey ? "Claude API key saved (paste to replace)" : "Claude API key (sk-ant-…)", text: $apiKey)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                HStack {
                    Button(keySaved ? "Saved" : "Save key") { Keychain.set(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), for: "anthropicKey"); apiKey = ""; keySaved = true; ai.objectWillChange.send() }
                        .disabled(apiKey.isEmpty)
                    if ai.hasClaudeKey { Button("Remove key", role: .destructive) { Keychain.set("", for: "anthropicKey"); ai.objectWillChange.send() } }
                }
                Picker("Claude model", selection: Binding(get: { ai.claudeModel }, set: { ai.claudeModel = $0 })) {
                    Text("Haiku (fast, cheapest)").tag("claude-haiku-5-5")
                    Text("Sonnet (smarter)").tag("claude-sonnet-5-5")
                }
            } header: { Text("Orbit AI") } footer: {
                Text("Apple Intelligence runs on the phone for free (iPhone 15 Pro or newer, iOS 26). Otherwise add an Anthropic API key from console.anthropic.com; usage is billed to that account. With neither, Orbit uses its offline planner.")
            }

            Section {
                LabeledContent("Ignoring work due before", value: RemoteConfig.current.cutoff.formatted(date: .abbreviated, time: .omitted))
                LabeledContent("Ignoring periods", value: RemoteConfig.current.ignorePeriods.prefix(3).joined(separator: ", "))
                LabeledContent("Schoology groups", value: RemoteConfig.current.ignoreGroups ? "Hidden" : "Shown")
            } header: { Text("Filters") } footer: {
                Text("MP1 ended 11/11, so its assignments are skipped and older items are cleared. These rules update automatically.")
            }

            Section {
                LabeledContent("Status", value: label(store.string(forKey: SyncEngine.schoologyStatusKey)))
                if let last = sync.lastSync {
                    LabeledContent("Last read", value: last.formatted(.relative(presentation: .named)))
                    LabeledContent("Items found", value: "\(store.integer(forKey: SyncEngine.lastCountKey))")
                }
                Button { showSchoology = true } label: { Label("Sign in to Schoology", systemImage: "person.crop.circle.badge.checkmark") }
                Button { Task { await sync.syncAll() } } label: { Label(sync.isSyncing ? (sync.status.isEmpty ? "Reading…" : sync.status) : "Read everything now", systemImage: "arrow.triangle.2.circlepath") }
                    .disabled(sync.isSyncing)
                Button(role: .destructive) {
                    Task { await SchoologySignIn.signOut(); store.set("signed out", forKey: SyncEngine.schoologyStatusKey) }
                } label: { Label("Sign out of Schoology", systemImage: "rectangle.portrait.and.arrow.right") }
            } header: { Text("Schoology · pway.schoology.com") } footer: {
                Text("Orbit opens your Schoology pages in the background (home, upcoming, overdue, activity feed, notifications, messages, grades, and every course's updates and materials) and collects everything into lists. It re-reads whenever you open the app, every 20 minutes on the Mac, and in the background on iPhone. Your password goes only to Schoology.")
            }

            Section {
                LabeledContent("Status", value: label(store.string(forKey: SyncEngine.genesisStatusKey)))
                Button { showGenesis = true } label: { Label("Sign in and import from Genesis", systemImage: "person.badge.key") }
            } header: { Text("Genesis · parents.pway.org") } footer: {
                Text("Sign in, then open Gradebook › Assignments. Orbit imports missing work and keeps re-reading it while the Genesis sign-in lasts.")
            }

            Section {
                Picker("Missing-work nag", selection: $nagHours) {
                    Text("Off").tag(0)
                    Text("Every hour").tag(1)
                    Text("Every 2 hours").tag(2)
                    Text("Every 3 hours").tag(3)
                    Text("Every 4 hours").tag(4)
                }
                .onChange(of: nagHours) { _, v in NotificationScheduler.shared.nagHours = v; Task { await sync.afterChange() } }
                Toggle("Alert me about new updates and messages", isOn: $announceUpdates)
                    .onChange(of: announceUpdates) { _, v in NotificationScheduler.shared.announceUpdates = v }
                #if os(iOS)
                Toggle("Lock Screen countdown (Live Activity)", isOn: $liveOn)
                    .onChange(of: liveOn) { _, v in LiveActivityManager.shared.isEnabled = v; Task { await sync.afterChange() } }
                #endif
                LabeledContent("Notifications", value: notifStatus == .authorized ? "On" : notifStatus == .denied ? "Off: turn on in Settings" : "Not set up")
                if notifStatus != .authorized {
                    Button("Turn on reminders") { Task { _ = await NotificationScheduler.shared.requestAuthorization(); await refreshNotif(); await sync.afterChange() } }
                }
                Button("Send a test reminder in 5 seconds") { testNotification() }
            } header: { Text("Reminders") } footer: {
                Text("Every deadline: 1 day, 3 h, 1 h and 15 min before. Missing work: repeated on your schedule between 7 am and 10 pm, plus an 8 pm check every night. New assignments, tests and anything newly missing alert you right away. Each alert has Done and Snooze.")
            }

            Section {
                TextField("webcal://pway.schoology.com/calendar/feed/ical/…", text: $feed, axis: .vertical)
                    .lineLimit(1...3)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .autocorrectionDisabled()
                    .onSubmit { sync.feedURLString = feed }
                Button("Save feed link") { sync.feedURLString = feed; Task { await sync.syncAll() } }
                    .disabled(SyncEngine.normalizedFeedURL(feed) == nil)
            } header: { Text("Backup: Schoology calendar feed (optional)") } footer: {
                Text("Keeps due dates coming in even when the Schoology sign-in has expired. In Schoology go to Calendar › export iCal and copy the link.")
            }

            Section {
                Button(copied ? "Copied" : "Copy last read report") { copyReport() }
            } header: { Text("Troubleshooting") } footer: {
                Text("If something on your Schoology account isn't showing up, copy this report and paste it to whoever is maintaining Orbit. It contains what Orbit read from each page.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .sheet(isPresented: $showSchoology) { SchoologySignInView().environmentObject(sync) }
        .sheet(isPresented: $showGenesis) { GenesisBrowserView() }
        .task { feed = sync.feedURLString; await refreshNotif() }
    }

    private func label(_ s: String?) -> String {
        guard let s, !s.isEmpty else { return "Not connected" }
        return s == "ok" ? "Connected" : s.prefix(1).uppercased() + s.dropFirst()
    }

    private func refreshNotif() async {
        notifStatus = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func copyReport() {
        let report = SchoologyCrawler.shared.debugReport()
        #if os(iOS)
        UIPasteboard.general.string = report
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        #endif
        copied = true
    }

    private func testNotification() {
        let c = UNMutableNotificationContent()
        c.title = "Orbit is watching your deadlines"
        c.body = "This is what a reminder looks like. Long-press it for Done and Snooze."
        c.categoryIdentifier = NotificationScheduler.category
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "orbit-test", content: c,
                                                                     trigger: UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)))
    }
}
