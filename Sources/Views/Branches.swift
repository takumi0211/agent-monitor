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
    let switchTeam: (Int) -> Void
    let track: (String, Bool) -> Void
    let choose: (Session) -> Void
    let open: (Session) -> Void
    @EnvironmentObject var model: Monitor
    @Environment(\.accessibilityReduceMotion) var reduced

    private struct Layout {
        let nodes: [Session]
        let points: [String: CGPoint]
        var root = CGPoint(x: 170, y: 54)
    }

    private func layout() -> Layout {
        let all = parent == nil ? model.rows : children
        let direct = parent == nil ? all : all.filter { $0.parent == parent?.uid }
        let byParent = Dictionary(grouping: children, by: { $0.parent ?? "" })
        if !direct.contains(where: { byParent[$0.uid] != nil }) {
            let nodes = all.prefix(26).sorted { ($0.started ?? $0.updated) < ($1.started ?? $1.updated) }
            return Layout(
                nodes: nodes,
                points: Dictionary(
                    uniqueKeysWithValues:
                        nodes.enumerated().map { ($1.uid, point($0, nodes.count)) }))
        }

        // Allocate contiguous columns to each sibling group so no links cross.
        let roots = Array(direct.prefix(12))
        var budget = 12 - roots.count
        var groups = [[Session]]()
        for node in roots {
            let group = Array((byParent[node.uid] ?? []).prefix(budget + 1))
            budget -= max(0, group.count - 1)
            groups.append(group)
        }
        let slots = groups.reduce(0) { $0 + max(1, $1.count) }
        let pitch = min(64, 286 / CGFloat(max(1, slots - 1)))
        let start = 170 - CGFloat(slots - 1) * pitch / 2
        var points = [String: CGPoint]()
        var column = 0
        for (node, group) in zip(roots, groups) {
            let width = max(group.count, 1)
            let center = CGFloat(column) + CGFloat(width - 1) / 2
            points[node.uid] = CGPoint(x: start + center * pitch, y: 86)
            for (offset, child) in group.enumerated() {
                points[child.uid] = CGPoint(x: start + CGFloat(column + offset) * pitch, y: 122)
            }
            column += width
        }
        return Layout(nodes: roots + groups.flatMap { $0 }, points: points, root: CGPoint(x: 170, y: 48))
    }
    private func point(_ i: Int, _ count: Int) -> CGPoint {
        let u = CGFloat(i) - CGFloat(count - 1) / 2
        let offset = u * min(48, 286 / CGFloat(max(count - 1, 1)))
        let tier: CGFloat = count > 14 && i.isMultiple(of: 2) ? 25 : 0
        return CGPoint(x: 170 + offset, y: 113 - 20 * pow(offset / 146, 2) - tier)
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

    private func arrow(_ direction: Int) -> some View {
        let label = direction < 0 ? "Previous team" : "Next team"
        return Button {
            switchTeam(direction)
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.accentInk)
                .frame(width: 26, height: 26).background(Circle().fill(Color.ink.opacity(0.055)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    var body: some View {
        let plot = layout()
        let shown = plot.nodes
        let multiple = TaskTree(model.treeRows).entries().filter { $0.depth == 0 && $0.count > 0 }.count > 1
        let hovered = shown.first { $0.uid == hover }
        let roster = parent == nil ? model.rows : children
        let current = hovered ?? parent ?? roster.first
        let visibleIDs = Set(shown.map(\.uid))
        let overflow = roster.filter { !visibleIDs.contains($0.uid) }
        return VStack(spacing: 0) {
            HStack {
                Text(parent == nil ? "SESSIONS" : "TEAM TREE").tracking(1.5)
                Spacer()
                Text(summary(roster))
                if !overflow.isEmpty {
                    Menu {
                        ForEach(overflow, id: \.uid) { node in
                            Button(model.name(node) + " · " + node.phase.label) { choose(node) }
                        }
                    } label: {
                        Text("+\(overflow.count)").foregroundStyle(Color.accentInk)
                    }
                    .menuStyle(.borderlessButton).fixedSize().help("Other agents")
                }
            }.font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(Color.muted).padding(
                .horizontal, 14)
            ZStack(alignment: .topLeading) {
                TimelineView(
                    .animation(minimumInterval: 1 / 24, paused: reduced || !shown.contains { $0.phase == .running })
                ) { tick in
                    Canvas { context, _ in
                        for (i, node) in shown.enumerated() {
                            guard let p = plot.points[node.uid] else { continue }
                            let focus = hover == node.uid || hovered?.parent == node.uid
                            let live = node.phase == .running
                            let color = node.signal
                            var path = Path()
                            let origin = node.parent.flatMap { plot.points[$0] } ?? plot.root
                            let middle = (origin.y + p.y) / 2
                            path.move(to: origin)
                            path.addCurve(
                                to: p, control1: CGPoint(x: origin.x, y: middle),
                                control2: CGPoint(x: p.x, y: middle))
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
                }.frame(width: 340, height: 136)
                if parent != nil {
                    Rectangle().fill(Color.accentInk.opacity(0.46)).frame(width: 1, height: plot.root.y - 21)
                        .position(x: 170, y: (plot.root.y + 21) / 2).accessibilityHidden(true)
                }
                HStack(spacing: 5) {
                    Image(systemName: "laptopcomputer").font(.system(size: 15, weight: .medium))
                    Text("You").font(.system(size: 11, weight: .medium))
                }.foregroundStyle(Color.ink)
                    .help("You · MacBook").accessibilityElement(children: .combine)
                    .position(x: 170, y: parent == nil ? plot.root.y : 12)
                if let parent {
                    Button {
                        open(parent)
                    } label: {
                        ZStack {
                            Circle().fill(Color(red: 0.095, green: 0.1, blue: 0.095))
                            Circle().strokeBorder(parent.signal.opacity(0.78), lineWidth: 1.4)
                            ProviderMark(provider: parent.provider).frame(width: 20, height: 20)
                        }.frame(width: 32, height: 32).shadow(color: parent.signal.opacity(0.24), radius: 7)
                    }.buttonStyle(.plain).position(plot.root)
                        .help(model.name(parent) + " · " + parent.displayModel)
                        .accessibilityLabel("Lead, " + spoken(parent))
                        .accessibilityHint("Shows details")
                }
                if multiple {
                    arrow(-1).position(x: 29, y: plot.root.y)
                    arrow(1).position(x: 311, y: plot.root.y)
                }
                ForEach(shown, id: \.uid) { node in
                    leaf(node, detailed: shown.count <= 9).position(plot.points[node.uid] ?? plot.root)
                }
            }.frame(width: 340, height: 136)
            VStack(spacing: 4) {
                if let current {
                    HStack(spacing: 5) {
                        Text(model.name(current)).foregroundStyle(Color.ink).help(model.name(current))
                        Text("·").foregroundStyle(Color.muted)
                        Text(current.phase.label).foregroundStyle(current.signal)
                    }.font(.system(size: 12, weight: .medium))
                    Text(model.caption(current).isEmpty ? current.provider.rawValue : model.caption(current))
                        .foregroundStyle(Color.accentInk).font(.system(size: 11))
                } else {
                    Text(roster.isEmpty ? "All quiet" : "Recent sessions").foregroundStyle(Color.ink)
                }
            }.lineLimit(1).frame(height: 38).padding(.horizontal, 12)
        }.frame(width: 340, height: 216)
            .background(
                RadialGradient(
                    colors: [Color.accentInk.opacity(0.067), Color.white.opacity(0.024)], center: .top,
                    startRadius: 0, endRadius: 230), in: RoundedRectangle(cornerRadius: 17))
    }

    private func spoken(_ node: Session) -> String {
        model.name(node) + ", " + node.displayModel + ", " + node.phase.label
    }

    private func leaf(_ node: Session, detailed: Bool) -> some View {
        let selected = hover == node.uid
        let size: CGFloat = detailed ? 26 : 19
        let mark: CGFloat = detailed ? 16 : 12
        return Button {
            choose(node)
        } label: {
            ZStack {
                Circle().fill(Color(red: 0.09, green: 0.095, blue: 0.09))
                Circle().strokeBorder(node.signal.opacity(selected ? 1 : 0.72), lineWidth: selected ? 2 : 1)
                ProviderMark(provider: node.provider).frame(width: mark, height: mark)
                if node.attention || node.phase == .done || node.phase == .failed {
                    let symbol =
                        node.attention
                        ? "exclamationmark.circle.fill"
                        : node.phase == .done ? "checkmark.circle.fill" : "xmark.circle.fill"
                    Image(systemName: symbol).font(.system(size: detailed ? 11 : 9, weight: .semibold))
                        .foregroundStyle(node.signal).background(Circle().fill(.black))
                        .offset(x: size * 0.37, y: -size * 0.34)
                }
            }.frame(width: size, height: size)
                .shadow(color: node.signal.opacity(selected ? 0.48 : node.phase == .running ? 0.16 : 0), radius: 5)
                .frame(width: detailed ? 29 : 22, height: detailed ? 30 : 24).contentShape(Circle())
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
