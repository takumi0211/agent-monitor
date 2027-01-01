import SwiftUI

/// Keep the connectors anchored to the row above, even during a partial swipe.
struct BranchStrip<Node: View>: View {
    let level: BranchLevel
    @Binding var selection: Int?
    let hover: String?
    @ViewBuilder let node: (TaskTree.Entry) -> Node
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var offset: CGFloat = 0

    private func arrow(_ step: Int) -> some View {
        let target = level.index + step
        let enabled = (0..<level.count).contains(target)
        let label = step < 0 ? "Previous agents in this row" : "Next agents in this row"
        return Button {
            withAnimation(reduced ? nil : .easeInOut(duration: 0.22)) { selection = target }
        } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.accentInk)
                .frame(width: 28, height: 32).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.25)
            .accessibilityLabel(label).help(label)
            .position(x: step < 0 ? 15 : 325, y: 26)
    }

    private var links: some View {
        Canvas { context, _ in
            let first = max(0, min(level.count - 1, Int(offset / 340)))
            for page in first...min(first + 1, level.count - 1) {
                for slot in level.slice(page).indices {
                    let entry = level.nodes[slot]
                    let x = level.x(slot) + CGFloat(page) * 340 - offset
                    guard (-15...355).contains(x) else { continue }
                    if entry.count > 0 && !entry.folded {
                        var stem = Path()
                        stem.move(to: CGPoint(x: x, y: 38))
                        stem.addLine(to: CGPoint(x: x, y: level.height))
                        context.stroke(stem, with: .color(Color.accentInk.opacity(0.58)), lineWidth: 1.25)
                    }
                    let origin = entry.row.parent.flatMap { level.origins[$0] } ?? 170
                    var path = Path()
                    path.move(to: CGPoint(x: origin, y: 0))
                    path.addCurve(to: CGPoint(x: x, y: 26), control1: CGPoint(x: origin, y: 12),
                                  control2: CGPoint(x: x, y: 12))
                    let active = entry.uid == hover || entry.row.attention
                    context.stroke(path, with: .color(entry.row.signal.opacity(active ? 1 : 0.58)),
                                   lineWidth: active ? 2 : 1.25)
                }
            }
        }.allowsHitTesting(false)
    }

    private func row(_ page: Int) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(level.slice(page).indices, id: \.self) { slot in
                node(level.nodes[slot]).position(x: level.x(slot), y: 26)
            }
        }.frame(width: 340, height: level.height)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            links
            if level.count == 1 {
                row(0)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(0..<level.count, id: \.self) { i in row(i).id(i) }
                    }.scrollTargetLayout()
                }.scrollIndicators(.hidden).scrollTargetBehavior(.paging)
                    .scrollPosition(id: $selection, anchor: .leading)
                    .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in
                        offset = x
                    }
                arrow(-1)
                arrow(1)
                Text("\(level.index + 1) / \(level.count)")
                    .font(.system(size: 10, weight: .medium)).monospacedDigit()
                    .foregroundStyle(Color.accentInk).position(x: 170, y: 53)
                    .allowsHitTesting(false)
            }
        }.frame(width: 340, height: level.height)
            .onChange(of: level.count) { if level.count == 1 { offset = 0 } }
    }
}
