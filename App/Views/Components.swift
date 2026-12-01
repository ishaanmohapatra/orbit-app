import SwiftUI
import SwiftData

// MARK: - Pieces

struct EmptyCard: View {
    let text: String
    var body: some View {
        Text(text).foregroundStyle(.secondary).padding(22).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])).foregroundStyle(.quaternary))
    }
}

struct UpdateCard: View {
    let item: Assignment
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if !item.isRead { Circle().fill(Color.blue).frame(width: 8, height: 8) }
                Image(systemName: item.kind.symbol).foregroundStyle(.secondary)
                Text(item.author ?? item.kind.label).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(item.course).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Text((item.postedAt ?? item.firstSeenAt).formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary)
            }
            Text(item.body ?? item.title).font(.body).lineLimit(4).foregroundStyle(.primary).multilineTextAlignment(.leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.quaternary.opacity(item.isRead ? 0.3 : 0.6)))
    }
}

struct Figure: View {
    let value: Int; let label: String; let tint: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)").font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(tint)
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.quaternary.opacity(0.5)))
    }
}

struct Chip: View {
    let title: String; let on: Bool; var dot: Color? = nil; let action: () -> Void
    init(_ title: String, on: Bool, dot: Color? = nil, action: @escaping () -> Void) { self.title = title; self.on = on; self.dot = dot; self.action = action }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let dot { Circle().fill(dot).frame(width: 7, height: 7) }
                Text(title).lineLimit(1)
            }
            .font(.subheadline)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .foregroundStyle(on ? AnyShapeStyle(.background) : AnyShapeStyle(.primary))
            .background(Capsule().fill(on ? Color.primary : Color.clear))
            .overlay(Capsule().strokeBorder(on ? Color.clear : Color.secondary.opacity(0.35)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct AssignmentRow: View {
    @Environment(\.modelContext) private var ctx
    let assignment: Assignment
    var highlighted = false

    var body: some View {
        let a = assignment
        HStack(alignment: .center, spacing: 12) {
            if a.isWork {
                Button {
                    withAnimation(.snappy) { a.setDone(!a.isDone); try? ctx.save() }
                } label: {
                    ZStack {
                        Circle().strokeBorder(a.isLate ? Orbit.late : Orbit.color(for: a.course), lineWidth: 2)
                        if a.isDone {
                            Circle().fill(Orbit.color(for: a.course)).padding(4)
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        }
                    }.frame(width: 24, height: 24).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(a.isDone ? "Mark not done" : "Mark done")
            } else {
                Image(systemName: a.kind.symbol).foregroundStyle(Orbit.color(for: a.course)).frame(width: 44, height: 44)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(a.title).font(.body.weight(.medium)).strikethrough(a.isDone).foregroundStyle(a.isDone ? .secondary : .primary).lineLimit(2)
                HStack(spacing: 8) {
                    Text(a.course.isEmpty ? "No class" : a.course).lineLimit(1)
                    if a.isMissing { Tag(text: "Missing", tint: Orbit.late) }
                    if a.kind != .assignment { Tag(text: a.kind.label, tint: .secondary) }
                    if a.source == .genesis || a.source == .manual { Tag(text: a.source.label, tint: .secondary) }
                    if let g = a.grade { Text(g).monospacedDigit() }
                }.font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let d = a.due {
                Text(a.isLate || d.timeIntervalSinceNow > 6 * 86400 ? d.formatted(.dateTime.month(.abbreviated).day()) : d.formatted(date: .omitted, time: .shortened))
                    .font(.subheadline).monospacedDigit().foregroundStyle(a.isLate ? Orbit.late : .secondary)
            }
        }
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 12).fill(Orbit.signal.opacity(highlighted ? 0.08 : 0)))
    }
}

struct Tag: View {
    let text: String; let tint: Color
    var body: some View {
        Text(text).font(.caption2.weight(.medium)).padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(tint.opacity(0.12))).foregroundStyle(tint)
    }
}

/// Simple wrapping layout for legends.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, width: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > maxW, x > 0 { x = 0; y += rowH + spacing / 2; rowH = 0 }
            x += s.width + spacing; rowH = max(rowH, s.height); width = max(width, x)
        }
        return CGSize(width: min(width, maxW), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x + s.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowH + spacing / 2; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
    }
}

// MARK: - New design pieces

/// Soft background used behind every screen.
struct OrbitBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            (scheme == .dark ? Color(red: 0.05, green: 0.055, blue: 0.075) : Color(red: 0.965, green: 0.968, blue: 0.978))
            RadialGradient(colors: [Orbit.signal.opacity(scheme == .dark ? 0.16 : 0.10), .clear], center: .topTrailing, startRadius: 10, endRadius: 520)
            RadialGradient(colors: [Color.blue.opacity(scheme == .dark ? 0.14 : 0.07), .clear], center: .bottomLeading, startRadius: 10, endRadius: 600)
        }
        .ignoresSafeArea()
    }
}

/// Rounded card surface.
struct Card<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }
}

struct SectionTitle: View {
    let title: String
    var detail: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.bold))
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
            Spacer()
        }
    }
}

/// Ring showing the share of this week's work that's done.
struct ProgressRing: View {
    let done: Int
    let total: Int
    var body: some View {
        let f = total == 0 ? 1.0 : Double(done) / Double(total)
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: 9)
            Circle().trim(from: 0, to: f).stroke(AngularGradient(colors: [Orbit.signal, .pink, Orbit.signal], center: .center), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(Int(f * 100))%").font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit()
                Text("week").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(width: 70, height: 70)
        .animation(.spring, value: f)
    }
}

extension Assignment {
    /// Higher = do sooner. Missing work first, then nearest deadline, tests weigh more.
    var priority: Double {
        guard isWork, !isDone else { return -1 }
        var p = 0.0
        if isMissing || isLate { p += 1000 }
        if let d = due {
            let h = max(d.timeIntervalSinceNow / 3600, -500)
            p += h < 0 ? 500 - h : 400 / (1 + h / 6)
        }
        if kind == .test { p += 60 }
        return p
    }

    var snapshotItem: OrbitSnapshot.Item {
        .init(id: externalID, title: title, course: course, due: due, isMissing: isMissing, source: sourceRaw, kind: kindRaw)
    }
}
