import AVFoundation
import Foundation

/// Spoken "mission briefing": what's late, what's next, how long you have.
@MainActor
final class Briefing: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = Briefing()
    private let synth = AVSpeechSynthesizer()
    @Published var isSpeaking = false

    override init() {
        super.init()
        synth.delegate = self
    }

    static func script(for snap: OrbitSnapshot, now: Date = Date()) -> String {
        let hour = Calendar.current.component(.hour, from: now)
        var s = hour < 12 ? "Good morning. " : hour < 18 ? "Good afternoon. " : "Good evening. "
        s += "Here's your Orbit briefing. "
        if snap.items.isEmpty { return s + "Your orbit is clear. Nothing is open." }
        let late = snap.late
        if !late.isEmpty {
            s += "\(late.count) \(late.count == 1 ? "item needs" : "items need") rescue: "
            s += late.prefix(3).map { "\($0.title) for \($0.course)" }.joined(separator: "; ") + ". "
        }
        let soon = snap.upcoming.filter { ($0.due ?? .distantFuture).timeIntervalSince(now) < 48 * 3600 }
        if soon.isEmpty {
            s += "Nothing is due in the next two days. "
        } else {
            s += "Coming up: "
            s += soon.prefix(4).map { item -> String in
                let left = item.due.map { spoken($0.timeIntervalSince(now)) } ?? "soon"
                return "\(item.title), \(item.course), due in \(left)"
            }.joined(separator: ". ") + ". "
        }
        if let first = late.first ?? snap.next { s += "Start with \(first.title)." }
        return s
    }

    private static func spoken(_ t: TimeInterval) -> String {
        let m = Int(t / 60), h = m / 60, d = h / 24
        if d >= 1 { return "\(d) day\(d == 1 ? "" : "s") and \(h % 24) hours" }
        if h >= 1 { return "\(h) hour\(h == 1 ? "" : "s") and \(m % 60) minutes" }
        return "\(max(m, 1)) minutes"
    }

    func toggle(_ snap: OrbitSnapshot) {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate); return }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        let u = AVSpeechUtterance(string: Self.script(for: snap))
        u.voice = AVSpeechSynthesisVoice(identifier: "com.apple.voice.premium.en-US.Zoe")
            ?? AVSpeechSynthesisVoice(identifier: "com.apple.voice.enhanced.en-US.Samantha")
            ?? AVSpeechSynthesisVoice(language: "en-US")
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 1.02
        synth.speak(u)
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = true }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }
}

/// Lets notifications and Siri open a specific assignment.
@MainActor
final class AppRouter: ObservableObject {
    static let shared = AppRouter()
    @Published var selectedID: String?
    @Published var showAdd = false
    @Published var showSettings = false
    @Published var showSignIn = false
    @Published var showPlanner = false
    @Published var focusID: String?
    @Published var showFocus = false
}
