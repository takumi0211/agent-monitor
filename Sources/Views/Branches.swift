import SwiftUI

extension Session {
    var signal: Color {
        if attention { return Color(red: 0.97, green: 0.75, blue: 0.40) }
        switch phase {
        case .running: return Color(red: 0.59, green: 0.85, blue: 0.70)
        case .failed: return Color(red: 0.94, green: 0.53, blue: 0.44)
        case .done: return .accentInk
        default: return .muted
        }
    }
}

struct Branches: View {
    let parent: Session?
    let children: [Session]
    let hover: String?
    let track: (String, Bool) -> Void
    let choose: (Session) -> Void
    let open: (Session) -> Void
    @EnvironmentObject var model: Monitor
    @Environment(\.accessibilityReduceMotion) var reduced

    private var nodes: [Session] {
        let visible = (parent == nil ? model.rows : children)
        let limited = Array(visible.prefix(26))
        return limited.sorted { ($0.started ?? $0.updated) < ($1.started ?? $1.updated) }
    }
    private func point(_ i: Int, _ count: Int) -> CGPoint {
        let u = CGFloat(i) - CGFloat(count - 1) / 2
        let offset = u * min(48, 286 / CGFloat(max(count - 1, 1)))
        let tier: CGFloat = count > 14 && i.isMultiple(of: 2) ? 25 : 0
        return CGPoint(x: 170 + offset, y: 103 - 20 * pow(offset / 146, 2) - tier)
    }

    private func summary(_ rows: [Session]) -> String {
        let active = rows.filter { $0.phase == .running }.count
        let waits = rows.filter(\.attention).count
        let done = rows.filter { $0.phase == .done }.count
        var parts = [String]()
        if active > 0 { parts.append("\(active) running") }
        if waits > 0 { parts.append("\(waits) waiting") }
        if active == 0 && waits == 0 { parts.append("\(done) done") }
        parts.append("\(rows.count) total")
        return parts.joined(separator: "   ·   ")
    }

    var body: some View {
        let shown = nodes
        let hovered = model.rows.first { $0.uid == hover }
        let roster = parent == nil ? model.rows : children
        let current = hovered ?? parent
        return VStack(spacing: 0) {
            HStack {
                Text(parent == nil ? "SESSIONS" : "SUBAGENTS").tracking(1.5)
                Spacer()
                Text(summary(roster) + (roster.count > shown.count ? "   +\(roster.count - shown.count)" : ""))
            }.font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(Color.muted).padding(
                .horizontal, 14)
            ZStack(alignment: .topLeading) {
                TimelineView(
                    .animation(minimumInterval: 1 / 24, paused: reduced || !shown.contains { $0.phase == .running })
                ) { tick in
                    Canvas { context, _ in
                        for (i, node) in shown.enumerated() {
                            let p = point(i, shown.count)
                            let focus = hover == node.uid
                            let live = node.phase == .running
                            let color = node.signal
                            var path = Path()
                            path.move(to: CGPoint(x: 170, y: 26))
                            path.addCurve(to: p, control1: CGPoint(x: 170, y: 58), control2: CGPoint(x: p.x, y: 37))
                            let bright = live || node.attention || focus
                            context.stroke(
                                path, with: .color(color.opacity(focus ? 1 : bright ? 0.68 : 0.35)),
                                lineWidth: bright ? 1.45 : 0.85)
                            if live && !reduced {
                                let f = (tick.date.timeIntervalSinceReferenceDate / 2.25 + Double(i) * 0.22)
                                    .truncatingRemainder(dividingBy: 1)
                                context.stroke(
                                    path.trimmedPath(from: max(0, f - 0.11), to: f), with: .color(Color.ink),
                                    lineWidth: 2)
                            }
                        }
                    }
                }.frame(width: 340, height: 116)
                Button {
                    if let parent { open(parent) }
                } label: {
                    ZStack {
                        Circle().fill(Color(red: 0.11, green: 0.115, blue: 0.105))
                        Circle().stroke((parent?.signal ?? Color.accentInk).opacity(0.5), lineWidth: 1)
                        Image(
                            systemName: parent == nil
                                ? "circle.circle.fill" : "point.3.connected.trianglepath.dotted"
                        )
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(
                            parent?.signal ?? Color.accentInk)
                    }.frame(width: 31, height: 31)
                        .shadow(color: (parent?.signal ?? .accentInk).opacity(0.24), radius: 9)
                }.buttonStyle(.plain).position(x: 170, y: 26).disabled(parent == nil).help(
                    parent?.tool.map { "Tool · " + $0 } ?? "Open parent"
                )
                .accessibilityLabel(parent.map { "Lead, " + spoken($0) } ?? "No lead")
                .accessibilityHint("Shows details")
                .accessibilityHidden(parent == nil)
                ForEach(Array(shown.enumerated()), id: \.element.uid) { i, node in
                    leaf(node).position(point(i, shown.count))
                }
            }.frame(width: 340, height: 116)
            VStack(spacing: 4) {
                if let current {
                    HStack(spacing: 5) {
                        Text(model.name(current)).foregroundStyle(Color.ink)
                        Text("·").foregroundStyle(Color.muted)
                        Text(current.phase.label).foregroundStyle(current.signal)
                    }.font(.system(size: 12, weight: .medium))
                    Text(model.caption(current).isEmpty ? current.provider.rawValue : model.caption(current))
                        .foregroundStyle(Color.accentInk).font(.system(size: 11))
                } else {
                    Text(roster.isEmpty ? "All quiet" : "Recent sessions").foregroundStyle(Color.ink)
                }
            }.lineLimit(1).frame(height: 38).padding(.horizontal, 12)
        }.frame(width: 340, height: 196)
            .background(
                RadialGradient(
                    colors: [Color.accentInk.opacity(0.067), Color.white.opacity(0.024)], center: .top,
                    startRadius: 0, endRadius: 230), in: RoundedRectangle(cornerRadius: 17))
    }

    private func spoken(_ node: Session) -> String { model.name(node) + ", " + node.phase.label }

    private func leaf(_ node: Session) -> some View {
        let selected = hover == node.uid
        let size: CGFloat = selected ? 13 : 10
        return Button {
            choose(node)
        } label: {
            ZStack {
                if selected || node.phase == .running || node.attention {
                    Circle().fill(node.signal.opacity(0.16)).frame(width: 21, height: 21)
                }
                if node.phase == .running {
                    Circle().fill(node.signal).frame(width: size, height: size).shadow(
                        color: node.signal.opacity(0.6), radius: 4)
                } else {
                    Image(
                        systemName: node.attention
                            ? "exclamationmark.circle.fill"
                            : node.phase == .done
                                ? "checkmark.circle.fill" : node.phase == .failed ? "xmark.circle.fill" : "circle"
                    )
                    .foregroundStyle(node.signal.opacity(selected || node.attention ? 1 : 0.82)).font(
                        .system(size: size))
                }
            }.frame(width: 22, height: 26).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .onHover { track(node.uid, $0) }
            .onDisappear { track(node.uid, false) }
            .help(
                [model.name(node), model.caption(node), model.goal(node), node.phase.label, node.tool ?? ""].filter
                { !$0.isEmpty }
                .joined(separator: "\n")
            )
            .accessibilityLabel(spoken(node))
            .accessibilityHint("Shows details")
    }
}
