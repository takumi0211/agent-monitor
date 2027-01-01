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
    let hover: String?
    let folded: Set<String>
    let fold: (String) -> Void
    let switchTeam: (Int) -> Void
    let track: (String, Bool) -> Void
    let choose: (Session) -> Void
    let open: (Session) -> Void
    @FocusState private var focused: String?
    @EnvironmentObject var model: Monitor
    @Environment(\.accessibilityReduceMotion) var reduced

    private struct Layout {
        let nodes: [Session]
        let points: [String: CGPoint]
        var root = CGPoint(x: 170, y: 106)
        var ownerY: CGFloat = 43
        func diameter(at p: CGPoint) -> CGFloat {
            let space = points.values.filter { $0 != p }.map { hypot($0.x - p.x, $0.y - p.y) }.min() ?? 66
            let limit: CGFloat = ownerY == 30 ? 39 : 52
            return max(18, min(limit, space - 7, 2 * min(p.x, 340 - p.x) - 12))
        }
    }

    private func layout(visible: Set<String>, tree: TaskTree, children: [Session]) -> Layout {
        if parent == nil && !tree.children.isEmpty {
            let forest = SessionForest(tree: tree, folded: folded)
            return Layout(nodes: forest.nodes, points: forest.points, root: forest.origin, ownerY: forest.origin.y)
        }
        if let parent, folded.contains(parent.uid) {
            return Layout(nodes: [], points: [:], root: CGPoint(x: 170, y: 144), ownerY: 62)
        }
        let all = parent == nil ? model.rows : children
        let direct = parent == nil ? all : all.filter { $0.parent == parent?.uid }
        let byParent = Dictionary(grouping: children, by: { $0.parent ?? "" })
        if !direct.contains(where: { byParent[$0.uid] != nil }) {
            let nodes = all.prefix(26).sorted { ($0.started ?? $0.updated) < ($1.started ?? $1.updated) }
            return Layout(
                nodes: nodes,
                points: Dictionary(
                    uniqueKeysWithValues:
                        nodes.enumerated().map { ($1.uid, point($0, nodes.count)) }),
                root: CGPoint(x: 170, y: parent == nil ? (nodes.isEmpty ? 108 : 62) : 106),
                ownerY: parent == nil ? 62 : 43)
        }

        // Allocate contiguous columns to each sibling group so no links cross.
        let roots = Array(direct.prefix(12))
        var budget = 12 - roots.count
        var groups = [[Session]]()
        for node in roots {
            let group = Array(
                (byParent[node.uid] ?? []).lazy.filter { visible.contains($0.uid) }.prefix(budget + 1))
            budget -= max(0, group.count - 1)
            groups.append(group)
        }
        let slots = groups.reduce(0) { $0 + max(1, $1.count) }
        let pitch = SessionForest.pitch(slots)
        let start = 170 - CGFloat(slots - 1) * pitch / 2
        var points = [String: CGPoint]()
        var column = 0
        for (node, group) in zip(roots, groups) {
            let width = max(group.count, 1)
            let center = CGFloat(column) + CGFloat(width - 1) / 2
            points[node.uid] = CGPoint(x: start + center * pitch, y: 130)
            for (offset, child) in group.enumerated() {
                points[child.uid] = CGPoint(x: start + CGFloat(column + offset) * pitch, y: 180)
            }
            column += width
        }
        return Layout(
            nodes: roots + groups.flatMap { $0 }, points: points, root: CGPoint(x: 170, y: 80), ownerY: 30)
    }
    private func point(_ i: Int, _ count: Int) -> CGPoint {
        let u = CGFloat(i) - CGFloat(count - 1) / 2
        let offset = u * SessionForest.pitch(count)
        if count > 14 {
            let top: CGFloat = parent == nil ? 122 : 149
            return CGPoint(x: 170 + offset, y: i.isMultiple(of: 2) ? top : top + 34)
        }
        return CGPoint(
            x: 170 + offset, y: (parent == nil ? 146 : 173) - 14 * pow(offset / 146, 2))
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

    private func disclosure(_ row: Session, hidden: Bool, count: Int, waiting: Int) -> some View {
        let label = (hidden ? "Expand " : "Collapse ") + model.name(row)
        return Button {
            withAnimation(reduced ? nil : .easeOut(duration: 0.16)) { fold(row.uid) }
        } label: {
            Image(systemName: hidden ? "plus" : "minus")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(waiting > 0 ? Color.orange : Color.ink)
                .frame(width: 15, height: 15)
                .background(Circle().fill(Color(red: 0.16, green: 0.16, blue: 0.15)))
                .overlay(Circle().strokeBorder(Color.accentInk.opacity(0.45)))
                .frame(width: 19, height: 19).contentShape(Circle())
        }.buttonStyle(.plain).help(label + " · \(count) tasks · \(waiting) waiting")
            .accessibilityLabel(label).accessibilityValue("\(count) tasks, \(waiting) waiting")
    }

    @State private var pages = [Int: Int]()

    private func levelView(_ level: BranchLevel, depth: Int) -> some View {
        let selection = Binding<Int?>(
            get: { level.index },
            set: { value in
                guard let value, value != level.index, (0..<level.count).contains(value) else { return }
                pages = pages.filter { $0.key < depth }
                pages[depth] = value
            })
        return BranchStrip(level: level, selection: selection, hover: hover) { entry in
            ZStack {
                leaf(entry.row, size: entry.count > 0 ? 25 : 29)
                if entry.count > 0 {
                    disclosure(entry.row, hidden: entry.folded, count: entry.count, waiting: entry.waiting)
                        .offset(x: 10, y: 10)
                }
            }
        }
    }

    private func slides(_ levels: [BranchLevel]) -> some View {
        let top: CGFloat = parent == nil ? 39 : 81
        let available = 190 - top
        return ScrollView(.vertical) {
            VStack(spacing: 0) {
                ForEach(levels.indices, id: \.self) { depth in
                    levelView(levels[depth], depth: depth)
                }
            }.frame(minHeight: available, alignment: .top)
        }.scrollBounceBehavior(.basedOnSize, axes: .vertical)
            .frame(width: 340, height: available)
            .position(x: 170, y: top + available / 2)
            .onChange(of: parent?.uid) { pages.removeAll() }
    }

    var body: some View {
        let tree = TaskTree(model.treeRows, context: Set(model.contextRows.map(\.uid)))
        let closed = parent.map { folded.contains($0.uid) } ?? false
        let descendants = tree.entries(under: parent?.uid)
        let groups = Dictionary(uniqueKeysWithValues: descendants.filter { $0.count > 0 }.map { ($0.uid, $0) })
        let entries = tree.entries(under: parent?.uid, folded: folded)
        let visible = Set(entries.map(\.uid))
        let compact = layout(visible: visible, tree: tree, children: descendants.map(\.row))
        let compactIDs = Set(compact.nodes.map(\.uid))
        let wide = !closed && (entries.count > 16 || entries.contains { !compactIDs.contains($0.uid) })
        let levels = wide ? BranchLevel.make(entries, pages: pages) : []
        let plot = wide ? Layout(nodes: [], points: [:], root: CGPoint(x: 170, y: 63), ownerY: 21) : compact
        let shown = closed ? [] : plot.nodes.filter { visible.contains($0.uid) }
        let multiple = parent != nil && tree.entries().filter { $0.depth == 0 && $0.count > 0 }.count > 1
        let hovered = shown.first { $0.uid == (hover ?? focused) }
        let roster = descendants.filter { !$0.context }.map(\.row)
        let leadSize: CGFloat = wide ? 36 : plot.ownerY == 30 ? 40 : 52
        return ZStack(alignment: .topLeading) {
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
                        let origin = tree.parents[node.uid].flatMap { plot.points[$0] } ?? plot.root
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
            }.frame(width: 340, height: 216)
            if parent != nil {
                Rectangle().fill(Color.accentInk.opacity(0.46)).frame(width: 1, height: plot.root.y - plot.ownerY)
                    .position(x: 170, y: (plot.root.y + plot.ownerY) / 2).accessibilityHidden(true)
            }
            MacOwner().position(x: 170, y: parent == nil && !wide ? plot.root.y : plot.ownerY)
            if let parent {
                Button {
                    open(parent)
                } label: {
                    ZStack {
                        Circle().fill(Color(red: 0.095, green: 0.1, blue: 0.095))
                        Circle().strokeBorder(parent.signal.opacity(0.78), lineWidth: model.ring(parent))
                        ProviderMark(provider: parent.provider).frame(
                            width: leadSize * 0.68, height: leadSize * 0.68)
                    }.frame(width: leadSize, height: leadSize).shadow(color: parent.signal.opacity(0.24), radius: 7)
                }.buttonStyle(.plain).position(plot.root)
                    .help(model.name(parent) + " · " + parent.displayModel + "\n" + model.costHint(parent))
                    .accessibilityLabel("Lead, " + spoken(parent))
                    .accessibilityHint("Shows details")
            }
            if let parent, !roster.isEmpty {
                disclosure(
                    parent, hidden: closed, count: roster.count, waiting: roster.filter(\.attention).count
                )
                .position(x: plot.root.x + leadSize / 2 + 12, y: plot.root.y)
            }
            if !levels.isEmpty { slides(levels) }
            if multiple {
                arrow(-1).position(x: 29, y: 22)
                arrow(1).position(x: 311, y: 22)
            }
            ForEach(shown, id: \.uid) { node in
                let location = plot.points[node.uid] ?? plot.root
                let diameter = plot.diameter(at: location)
                leaf(node, size: diameter).position(location)
                if let group = groups[node.uid], parent == nil ? group.depth < 2 : node.parent == parent?.uid {
                    disclosure(
                        node, hidden: folded.contains(node.uid), count: group.count, waiting: group.waiting
                    )
                    .position(x: location.x + diameter * 0.38, y: location.y + diameter * 0.38)
                }
            }
            Button {
                model.costMode.toggle()
            } label: {
                Image(systemName: model.costMode ? "dollarsign.circle.fill" : "dollarsign.circle")
                    .font(.system(size: 14)).foregroundStyle(model.costMode ? Color.accentInk : Color.muted)
                    .frame(width: 26, height: 26).contentShape(Rectangle())
            }.buttonStyle(.plain).position(x: 18, y: 198)
                .help("Cost rings · thicker rings mean higher individual cost. Hover for team totals.")
                .accessibilityLabel("Cost rings").accessibilityValue(model.costMode ? "On" : "Off")
        }.frame(width: 340, height: 216)
            .background(
                RadialGradient(
                    colors: [Color.accentInk.opacity(0.067), Color.white.opacity(0.024)], center: .top,
                    startRadius: 0, endRadius: 230), in: RoundedRectangle(cornerRadius: 17))
    }

    private func spoken(_ node: Session) -> String {
        model.name(node) + ", " + node.displayModel + ", " + node.phase.label + ", " + model.costHint(node)
    }

    private func leaf(_ node: Session, size: CGFloat) -> some View {
        let selected = (hover ?? focused) == node.uid
        let mark = size * 0.67
        return Button {
            choose(node)
        } label: {
            ZStack {
                Circle().fill(Color(red: 0.09, green: 0.095, blue: 0.09))
                Circle().strokeBorder(
                    node.signal.opacity(selected ? 1 : 0.72), lineWidth: model.ring(node) + (selected ? 0.6 : 0))
                ProviderMark(provider: node.provider).frame(width: mark, height: mark)
                if node.attention || node.phase == .done || node.phase == .failed {
                    let symbol =
                        node.attention
                        ? "exclamationmark.circle.fill"
                        : node.phase == .done ? "checkmark.circle.fill" : "xmark.circle.fill"
                    Image(systemName: symbol).font(.system(size: max(9, size * 0.34), weight: .semibold))
                        .foregroundStyle(node.signal).background(Circle().fill(.black))
                        .offset(x: size * 0.37, y: -size * 0.34)
                }
            }.frame(width: size, height: size)
                .shadow(color: node.signal.opacity(selected ? 0.48 : node.phase == .running ? 0.16 : 0), radius: 5)
                .frame(width: size + 3, height: size + 3).contentShape(Circle())
        }.buttonStyle(.plain)
            .focused($focused, equals: node.uid)
            .onHover { track(node.uid, $0) }
            .onDisappear { track(node.uid, false) }
            .help(
                [
                    model.name(node), model.caption(node), model.goal(node), node.phase.label, node.tool ?? "",
                    model.costHint(node),
                ].filter { !$0.isEmpty }
                    .joined(separator: "\n")
            )
            .accessibilityLabel(spoken(node))
            .accessibilityHint("Shows details")
    }
}

/// The user sits above the running threads and does not contribute to task totals.
private struct MacOwner: View {
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.87), Color(white: 0.64)], startPoint: .topLeading,
                            endPoint: .bottomTrailing)
                    )
                    .overlay(alignment: .bottom) {
                        Capsule().fill(Color(white: 0.26)).frame(width: 36, height: 1)
                    }
                Image(systemName: "apple.logo").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color(white: 0.10)).offset(y: -0.5)
            }.frame(width: 44, height: 28)
            Capsule().fill(Color(white: 0.77)).frame(width: 50, height: 2)
        }
        .shadow(color: Color.accentInk.opacity(0.16), radius: 5)
        .accessibilityElement(children: .ignore).accessibilityLabel("You · MacBook")
        .help("You · MacBook")
    }
}
