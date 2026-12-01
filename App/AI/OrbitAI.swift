import Foundation
import SwiftData
import Security
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Orbit's assistant. It knows everything Orbit has read from Schoology and Genesis
/// (open work, missing work, grades, teacher updates) and answers in plain language.
/// Engines, in order of preference:
///   1. Apple Intelligence, on-device and free (iPhone 15 Pro or newer on iOS 26)
///   2. Claude, using your own Anthropic API key (Settings › AI)
///   3. Orbit's built-in planner (offline; rule-based)
@MainActor
final class OrbitAI: ObservableObject {
    static let shared = OrbitAI()

    enum Engine: String, CaseIterable, Identifiable {
        case auto, apple, claude, local
        var id: String { rawValue }
        var label: String {
            switch self {
            case .auto: return "Automatic"
            case .apple: return "Apple Intelligence (on-device)"
            case .claude: return "Claude (your API key)"
            case .local: return "Built-in planner (offline)"
            }
        }
    }

    struct Message: Identifiable, Equatable {
        let id = UUID()
        var fromUser: Bool
        var text: String
        var engine: String = ""
    }

    @Published var messages: [Message] = []
    @Published var thinking = false
    @Published var briefing: String?
    @Published var briefingDate: Date?

    private var defaults: UserDefaults { UserDefaults(suiteName: OrbitSnapshot.appGroup) ?? .standard }

    var engine: Engine {
        get { Engine(rawValue: defaults.string(forKey: "aiEngine") ?? "auto") ?? .auto }
        set { defaults.set(newValue.rawValue, forKey: "aiEngine"); objectWillChange.send() }
    }
    var claudeModel: String {
        get { defaults.string(forKey: "claudeModel") ?? "claude-haiku-5-5" }
        set { defaults.set(newValue, forKey: "claudeModel"); objectWillChange.send() }
    }

    // MARK: - Availability

    var appleAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    var appleStatus: String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return "Ready on this device"
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return "This device doesn't support Apple Intelligence"
                case .appleIntelligenceNotEnabled: return "Turn on Apple Intelligence in Settings"
                case .modelNotReady: return "Apple Intelligence is still downloading"
                @unknown default: return "Not available"
                }
            }
        }
        return "Needs iOS 26 / macOS 26"
        #else
        return "Not included in this build"
        #endif
    }

    var hasClaudeKey: Bool { !(Keychain.get("anthropicKey") ?? "").isEmpty }

    var activeEngine: Engine {
        switch engine {
        case .auto: return appleAvailable ? .apple : hasClaudeKey ? .claude : .local
        case .apple: return appleAvailable ? .apple : .local
        case .claude: return hasClaudeKey ? .claude : .local
        case .local: return .local
        }
    }

    // MARK: - Public API

    func ask(_ question: String) async {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        messages.append(Message(fromUser: true, text: q))
        thinking = true; defer { thinking = false }
        let (text, used) = await answer(q, history: Array(messages.dropLast().suffix(8)))
        messages.append(Message(fromUser: false, text: text, engine: used.label))
    }

    func makeBriefing(force: Bool = false) async {
        if !force, let d = briefingDate, Date().timeIntervalSince(d) < 3 * 3600, briefing != nil { return }
        let (text, _) = await answer("Give me my briefing: in 3 to 5 short lines, say what's missing, what's due next, and exactly what to work on first tonight. Be specific with assignment names and times. No intro.", history: [], short: true)
        briefing = text
        briefingDate = Date()
    }

    func summarize(_ item: Assignment) async -> String {
        let prompt = """
        Explain this \(item.kind.label.lowercased()) for a high-school student in 2–4 short sentences: what it asks for, when it's due, and a first concrete step.
        Title: \(item.title)
        Class: \(item.course)
        Due: \(item.due.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "none")
        Missing: \(item.isMissing ? "yes" : "no")
        Text: \(String((item.body ?? "").prefix(2500)))
        """
        return await answer(prompt, history: [], short: true, includeContext: false).0
    }

    func summarizeUpdates() async -> String {
        await answer("Summarize what teachers posted recently (TEACHER UPDATES). Group by class, one or two bullets each, and call out anything that changes a due date, announces a test, or asks the student to do something.", history: []).0
    }

    func summarizeTip() async -> String {
        await answer("In one or two encouraging sentences, give the single most useful tip for tonight's work session, naming the assignment to start with.", history: [], short: true).0
    }

    func clearChat() { messages.removeAll() }

    // MARK: - Engines

    private func answer(_ q: String, history: [Message], short: Bool = false, includeContext: Bool = true) async -> (String, Engine) {
        let context = includeContext ? Self.context(compact: activeEngine == .apple) : ""
        let system = Self.systemPrompt + (RemoteConfig.current.aiSystemPrompt.isEmpty ? "" : "\n" + RemoteConfig.current.aiSystemPrompt)
        switch activeEngine {
        case .apple:
            if let t = await appleAnswer(system: system, context: context, question: q, history: history) { return (t, .apple) }
            return (LocalBrain.answer(q), .local)
        case .claude:
            do { return (try await claudeAnswer(system: system, context: context, question: q, history: history, maxTokens: short ? 400 : 1200), .claude) }
            catch { return ("Claude couldn't answer (\(error.localizedDescription)). Here's what I can tell you offline:\n\n" + LocalBrain.answer(q), .local) }
        default:
            return (LocalBrain.answer(q), .local)
        }
    }

    static let systemPrompt = """
    You are Orbit, a sharp, warm study assistant for a high-school student in Piscataway, NJ. \
    You see their Schoology and Genesis data below: open assignments, tests, missing work, grades and teacher updates. \
    Be concrete: name assignments, classes, due times. Prioritize missing work, then the nearest deadlines, then tests. \
    When asked for a plan, give time blocks with start times. Keep answers short and skimmable. \
    Never invent assignments that aren't in the data; if something isn't there, say so.
    """

    private func appleAnswer(system: String, context: String, question: String, history: [Message]) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            let convo = history.map { ($0.fromUser ? "Student: " : "Orbit: ") + $0.text }.joined(separator: "\n")
            let session = LanguageModelSession(instructions: system + "\n\nTODAY: \(Date().formatted(date: .complete, time: .shortened))\n\nDATA:\n" + context)
            do {
                let r = try await session.respond(to: (convo.isEmpty ? "" : "Conversation so far:\n\(convo)\n\n") + question)
                return r.content
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }

    private func claudeAnswer(system: String, context: String, question: String, history: [Message], maxTokens: Int) async throws -> String {
        guard let key = Keychain.get("anthropicKey"), !key.isEmpty else { throw URLError(.userAuthenticationRequired) }
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!, timeoutInterval: 60)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        var msgs: [[String: String]] = history.map { ["role": $0.fromUser ? "user" : "assistant", "content": $0.text] }
        while msgs.first?["role"] == "assistant" { msgs.removeFirst() }
        msgs.append(["role": "user", "content": question])
        let body: [String: Any] = [
            "model": claudeModel,
            "max_tokens": maxTokens,
            "system": system + "\n\nTODAY: \(Date().formatted(date: .complete, time: .shortened))\n\nDATA:\n" + context,
            "messages": msgs
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        if (resp as? HTTPURLResponse)?.statusCode != 200 {
            let msg = ((json?["error"] as? [String: Any])?["message"] as? String) ?? "HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)"
            throw NSError(domain: "Claude", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        let parts = (json?["content"] as? [[String: Any]]) ?? []
        return parts.compactMap { $0["text"] as? String }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - What the AI knows

    static func context(compact: Bool) -> String {
        let ctx = Persistence.shared.mainContext
        let all = (try? ctx.fetch(FetchDescriptor<Assignment>())) ?? []
        let now = Date()
        let f: (Date?) -> String = { $0.map { $0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()) } ?? "no date" }
        let work = all.filter { $0.isWork && !$0.isDone }.sorted { Assignment.sortKey($0) < Assignment.sortKey($1) }
        let missing = work.filter(\.isLate)
        let upcoming = work.filter { !$0.isLate }.prefix(compact ? 12 : 40)
        let events = all.filter { $0.kind == .event && ($0.due ?? .distantPast) > now }.sorted { Assignment.sortKey($0) < Assignment.sortKey($1) }.prefix(compact ? 5 : 15)
        let graded = all.filter { $0.grade != nil }.prefix(compact ? 8 : 30)
        let updates = all.filter { $0.kind.isFeed }.sorted { ($0.postedAt ?? $0.firstSeenAt) > ($1.postedAt ?? $1.firstSeenAt) }.prefix(compact ? 5 : 20)
        let bodyLimit = compact ? 160 : 500

        var lines: [String] = []
        lines.append("MISSING (\(missing.count)):")
        lines += missing.prefix(compact ? 10 : 40).map { "- \($0.title) | \($0.course) | was due \(f($0.due))\($0.grade.map { " | grade \($0)" } ?? "")" }
        lines.append("UPCOMING WORK:")
        lines += upcoming.map { "- [\($0.kind.label)] \($0.title) | \($0.course) | due \(f($0.due))" }
        if !events.isEmpty { lines.append("EVENTS:"); lines += events.map { "- \($0.title) | \($0.course) | \(f($0.due))" } }
        if !graded.isEmpty { lines.append("RECENT GRADES:"); lines += graded.map { "- \($0.title) | \($0.course) | \($0.grade ?? "")" } }
        if !updates.isEmpty {
            lines.append("TEACHER UPDATES:")
            lines += updates.map { "- \($0.author ?? "Teacher") in \($0.course) (\(f($0.postedAt))): \(String(($0.body ?? $0.title).replacingOccurrences(of: "\n", with: " ").prefix(bodyLimit)))" }
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Offline planner

/// Rule-based answers so the assistant always works, even with no AI engine.
enum LocalBrain {
    @MainActor
    static func answer(_ q: String) -> String {
        let ctx = Persistence.shared.mainContext
        let all = (try? ctx.fetch(FetchDescriptor<Assignment>())) ?? []
        let ql = q.lowercased()
        let now = Date()
        var work = all.filter { $0.isWork && !$0.isDone }.sorted { Assignment.sortKey($0) < Assignment.sortKey($1) }
        if let course = Set(all.map(\.course)).first(where: { !$0.isEmpty && ql.contains(firstWord($0)) }) {
            work = work.filter { $0.course == course }
        }
        let missing = work.filter(\.isLate)
        let soon = work.filter { !$0.isLate && ($0.due ?? .distantFuture).timeIntervalSince(now) < 3 * 86400 }
        let fmt: (Assignment) -> String = { a in
            "• \(a.title) (\(a.course))" + (a.due.map { " — " + ($0 < now ? "was due " : "due ") + $0.formatted(.dateTime.weekday(.abbreviated).hour().minute()) } ?? "")
        }

        if ql.contains("missing") || ql.contains("late") || ql.contains("overdue") {
            return missing.isEmpty ? "Nothing is missing right now. 🎯" : "Missing (\(missing.count)):\n" + missing.prefix(10).map(fmt).joined(separator: "\n") + "\n\nStart with the first one; turning in late work usually beats a zero."
        }
        if ql.contains("update") || ql.contains("announce") || ql.contains("teacher") || ql.contains("post") {
            let ups = all.filter { $0.kind.isFeed }.sorted { ($0.postedAt ?? $0.firstSeenAt) > ($1.postedAt ?? $1.firstSeenAt) }.prefix(6)
            return ups.isEmpty ? "No teacher updates yet." : "Latest updates:\n" + ups.map { "• \($0.author ?? "Teacher") (\($0.course)): \(String(($0.body ?? $0.title).prefix(140)))" }.joined(separator: "\n")
        }
        // Default: a plan for tonight.
        var plan: [String] = []
        var t = max(now, Calendar.current.date(bySettingHour: 16, minute: 0, second: 0, of: now) ?? now)
        let queue = Array(missing.prefix(3)) + Array(soon.prefix(4))
        for a in queue.prefix(5) {
            let mins = a.kind == .test ? 45 : a.isMissing ? 40 : 30
            plan.append("\(t.formatted(date: .omitted, time: .shortened)) — \(a.title) (\(a.course)), \(mins) min")
            t = t.addingTimeInterval(Double(mins + 10) * 60)
        }
        var out = ""
        if !missing.isEmpty { out += "\(missing.count) missing. " }
        if let n = work.first(where: { !$0.isLate }), let d = n.due { out += "Next due: \(n.title), \(d.formatted(.dateTime.weekday(.abbreviated).hour().minute())).\n\n" }
        out += plan.isEmpty ? "You're clear for now. Get ahead on next week's work or review for upcoming tests." : "Plan:\n" + plan.joined(separator: "\n")
        out += "\n\n(Offline planner. Turn on Apple Intelligence or add a Claude key in Settings for full answers.)"
        return out
    }

    private static func firstWord(_ s: String) -> String {
        (s.lowercased().split(whereSeparator: { !$0.isLetter }).first.map(String.init) ?? s.lowercased())
    }
}

// MARK: - Keychain

enum Keychain {
    static func set(_ value: String, for key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key, kSecAttrService as String: "orbit"]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key, kSecAttrService as String: "orbit",
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}
