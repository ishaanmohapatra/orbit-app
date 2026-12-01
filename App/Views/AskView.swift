import SwiftUI

/// Chat with Orbit's AI about your schoolwork.
struct AskView: View {
    @StateObject private var ai = OrbitAI.shared
    @State private var draft = ""
    @FocusState private var focused: Bool

    private let suggestions = [
        "What should I work on tonight?",
        "What's missing and how do I fix it?",
        "Summarize this week's teacher updates",
        "Make me a study plan for my next test",
        "Which class needs the most attention?",
        "What's due tomorrow?"
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if ai.messages.isEmpty { welcome }
                        ForEach(ai.messages) { m in bubble(m).id(m.id) }
                        if ai.thinking {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Orbit is thinking…").font(.subheadline).foregroundStyle(.secondary)
                            }
                            .id("thinking")
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: ai.messages.count) { _, _ in
                    withAnimation { proxy.scrollTo(ai.messages.last?.id, anchor: .bottom) }
                }
                .onChange(of: ai.thinking) { _, t in if t { withAnimation { proxy.scrollTo("thinking", anchor: .bottom) } } }
            }
            inputBar
        }
        .background(OrbitBackground())
        .navigationTitle("Ask Orbit")
        .toolbar {
            if !ai.messages.isEmpty {
                ToolbarItem(placement: .navigation) { Button("New chat") { ai.clearChat() } }
            }
            OrbitToolbar()
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 16) {
            ZStack {
                Circle().fill(LinearGradient(colors: [.purple, Orbit.signal], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 64, height: 64)
                Image(systemName: "sparkles").font(.system(size: 28, weight: .semibold)).foregroundStyle(.white)
            }
            Text("Ask about anything on your Schoology").font(.title2.weight(.bold))
            Text("Orbit knows your assignments, missing work, grades and teacher updates. Running on: \(ai.activeEngine.label).")
                .font(.subheadline).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(suggestions, id: \.self) { s in
                    Button { send(s) } label: {
                        HStack {
                            Text(s).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 20)
    }

    private func bubble(_ m: OrbitAI.Message) -> some View {
        HStack {
            if m.fromUser { Spacer(minLength: 40) }
            VStack(alignment: m.fromUser ? .trailing : .leading, spacing: 4) {
                Text(LocalizedStringKey(m.text))
                    .font(.body)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .foregroundStyle(m.fromUser ? .white : .primary)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(m.fromUser ? AnyShapeStyle(LinearGradient(colors: [Orbit.signal, .pink], startPoint: .topLeading, endPoint: .bottomTrailing))
                                             : AnyShapeStyle(.regularMaterial))
                    )
                if !m.fromUser && !m.engine.isEmpty {
                    Text(m.engine).font(.caption2).foregroundStyle(.secondary)
                }
            }
            if !m.fromUser { Spacer(minLength: 40) }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            TextField("Ask Orbit…", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .focused($focused)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .onSubmit { send(draft) }
            Button { send(draft) } label: {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 34)).foregroundStyle(draft.isEmpty ? Color.secondary : Orbit.signal)
            }
            .buttonStyle(.plain)
            .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || ai.thinking)
            .accessibilityLabel("Send")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.bar)
    }

    private func send(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !ai.thinking else { return }
        draft = ""
        Task { await ai.ask(t) }
    }
}
