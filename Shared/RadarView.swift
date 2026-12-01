import SwiftUI

/// The Orbit radar: "now" at the centre, rings at 1 day / 3 days / 1 week / 2 weeks,
/// one sector per class, every open assignment a blip that falls inward as its deadline nears.
struct RadarView: View {
    var items: [OrbitSnapshot.Item]
    var now: Date = Date()
    var showLabels: Bool = true
    var selectedID: String? = nil
    var sweepAngle: Angle? = nil
    var onSelect: ((String) -> Void)? = nil

    private let horizonHours = 336.0
    private let rings: [(Double, String)] = [(24, "Today"), (72, "3 days"), (168, "1 week"), (336, "2 weeks")]

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let R = max(min(size.width, size.height) / 2 - (showLabels ? 14 : 4), 10)
            let r0 = max(R * 0.11, 8)
            let blips = layout(center: c, R: R, r0: r0)

            ZStack {
                Canvas { ctx, _ in
                    // rings
                    for (i, ring) in rings.enumerated() {
                        let r = radius(hours: ring.0, R: R, r0: r0)
                        let path = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                        ctx.stroke(path, with: .color(.secondary.opacity(i == 0 ? 0.45 : 0.25)),
                                   style: StrokeStyle(lineWidth: i == 0 ? 1.4 : 1, dash: i == 0 ? [] : [2, 5]))
                    }
                    // sweep
                    if let a = sweepAngle {
                        var wedge = Path()
                        wedge.move(to: c)
                        wedge.addArc(center: c, radius: R, startAngle: .radians(a.radians - .pi * 32 / 180), endAngle: a, clockwise: false)
                        wedge.closeSubpath()
                        ctx.fill(wedge, with: .linearGradient(Gradient(colors: [Orbit.signal.opacity(0), Orbit.signal.opacity(0.22)]),
                                                              startPoint: c, endPoint: CGPoint(x: c.x + R * CGFloat(cos(a.radians)), y: c.y + R * CGFloat(sin(a.radians)))))
                    }
                    // sector dividers
                    let courses = sectors
                    if courses.count > 1 {
                        for i in courses.indices {
                            let ang = sectorStart(i, of: courses.count)
                            var p = Path()
                            p.move(to: CGPoint(x: c.x + r0 * CGFloat(cos(ang)), y: c.y + r0 * CGFloat(sin(ang))))
                            p.addLine(to: CGPoint(x: c.x + R * CGFloat(cos(ang)), y: c.y + R * CGFloat(sin(ang))))
                            ctx.stroke(p, with: .color(.secondary.opacity(0.18)), lineWidth: 1)
                        }
                    }
                    // core
                    let core = Path(ellipseIn: CGRect(x: c.x - r0, y: c.y - r0, width: r0 * 2, height: r0 * 2))
                    ctx.fill(core, with: .color(Color.primary.opacity(0.04)))
                    ctx.stroke(core, with: .color(Orbit.signal), lineWidth: 1.5)
                    // blips
                    for b in blips {
                        let size = b.id == selectedID ? b.size + 3 : b.size
                        if b.hot {
                            let halo = Path(ellipseIn: CGRect(x: b.point.x - size - 5, y: b.point.y - size - 5, width: (size + 5) * 2, height: (size + 5) * 2))
                            ctx.stroke(halo, with: .color(b.color.opacity(0.45)), lineWidth: 1)
                        }
                        let dot = Path(ellipseIn: CGRect(x: b.point.x - size, y: b.point.y - size, width: size * 2, height: size * 2))
                        ctx.fill(dot, with: .color(b.color))
                    }
                }

                if showLabels {
                    ForEach(rings.indices, id: \.self) { i in
                        let r = radius(hours: rings[i].0, R: R, r0: r0)
                        Text(rings[i].1)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .position(x: c.x + 24, y: c.y - r - 8)
                    }
                    Text("now").font(.caption2.weight(.semibold)).position(c)
                }

                if let onSelect {
                    ForEach(blips) { b in
                        Circle().fill(Color.clear).contentShape(Circle())
                            .frame(width: 30, height: 30)
                            .position(b.point)
                            .onTapGesture { onSelect(b.id) }
                            .accessibilityLabel(Text(b.label))
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Orbit radar, \(items.count) open assignments"))
    }

    // MARK: geometry

    private var sectors: [String] { Array(Set(items.map { $0.course.isEmpty ? "Other" : $0.course })).sorted() }

    private func sectorStart(_ i: Int, of n: Int) -> Double { -Double.pi / 2 + Double(i) * 2 * Double.pi / Double(max(n, 1)) }

    private func radius(hours: Double, R: CGFloat, r0: CGFloat) -> CGFloat {
        if hours <= 0 { return r0 * 0.55 }
        let f = sqrt(min(hours, horizonHours) / horizonHours)
        return r0 + (R - r0) * CGFloat(f)
    }

    struct Blip: Identifiable { let id: String; let point: CGPoint; let size: CGFloat; let color: Color; let hot: Bool; let label: String }

    private func layout(center c: CGPoint, R: CGFloat, r0: CGFloat) -> [Blip] {
        let courses = sectors
        let n = max(courses.count, 1)
        let span = 2 * Double.pi / Double(n)
        var out: [Blip] = []
        for (ci, course) in courses.enumerated() {
            let group = items.filter { ($0.course.isEmpty ? "Other" : $0.course) == course }
                .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
            for (gi, it) in group.enumerated() {
                let hours = it.due.map { $0.timeIntervalSince(now) / 3600 } ?? 0
                let late = it.isMissing || hours < 0
                let ang = sectorStart(ci, of: n) + span * (Double(gi) + 0.5) / Double(group.count)
                let r = radius(hours: late ? 0 : hours, R: R, r0: r0)
                let p = CGPoint(x: c.x + r * CGFloat(cos(ang)), y: c.y + r * CGFloat(sin(ang)))
                let size: CGFloat = hours < 24 ? 6.5 : hours < 72 ? 5 : 4
                out.append(Blip(id: it.id, point: p, size: size,
                                color: late ? Orbit.late : Orbit.color(for: course),
                                hot: !late && hours < 24, label: "\(it.title), \(course)"))
            }
        }
        return out
    }
}

#Preview {
    RadarView(items: OrbitSnapshot.preview.items).frame(width: 360, height: 360).padding()
}
