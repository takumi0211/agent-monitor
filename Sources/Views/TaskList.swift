import SwiftUI

struct TaskList: View {
    @EnvironmentObject private var model: Monitor
    let entries: [TaskTree.Entry]
    let selected: String?
    let fold: (String) -> Void
    let select: (String) -> Void
    let open: (Session) -> Void
    let edit: (Session) -> Void

    let hover: String?
    let track: (String, Bool) -> Void
    let pinned: String?
    let jump: Navigation.Jump?
    let finish: (Navigation.Jump) -> Void
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 17, style: .continuous)
    }

    var body: some View {
        content
            .frame(width: 340)
            .frame(maxHeight: .infinity)
            .background(shape.fill(Color.white.opacity(0.035)))
            .clipShape(shape)
    }

    @ViewBuilder private var content: some View {
        if entries.isEmpty { empty } else { list }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(entries, id: \.uid) { entry in
                        let row = entry.row
                        // One view per element lets the lazy stack resolve offscreen targets.
                        VStack(spacing: 0) {
                            HStack(spacing: 0) {
                                if entry.depth > 0 || entry.count > 0 {
                                    let inset = CGFloat(min(entry.depth, 3)) * 18 - 5
                                    let end = inset + (entry.count > 0 ? 8 : 24)
                                    if entry.depth > 0 {
                                        Path { path in
                                            path.move(to: CGPoint(x: inset, y: 0))
                                            path.addLine(to: CGPoint(x: inset, y: 22))
                                            path.addQuadCurve(
                                                to: CGPoint(x: inset + 6, y: 28), control: CGPoint(x: inset, y: 28))
                                            path.addLine(to: CGPoint(x: end, y: 28))
                                        }.stroke(Color.accentInk.opacity(0.32), lineWidth: 1)
                                            .frame(width: end, height: 56)
                                            .overlay(alignment: .leading) {
                                                if entry.depth >= 4 {
                                                    Text("L\(entry.depth)")
                                                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                                        .foregroundStyle(Color.accentInk)
                                                        .lineLimit(1).minimumScaleFactor(0.7)
                                                        .frame(width: 36).padding(.leading, 4)
                                                }
                                            }
                                            .accessibilityHidden(true)
                                    }
                                    if entry.count > 0 {
                                        Button {
                                            fold(row.uid)
                                        } label: {
                                            Image(systemName: entry.folded ? "chevron.right" : "chevron.down")
                                                .font(.system(size: 10, weight: .semibold))
                                                .frame(width: 26, height: 40).contentShape(Rectangle())
                                        }.buttonStyle(.plain).foregroundStyle(Color.accentInk)
                                            .accessibilityLabel(
                                                (entry.folded ? "Expand " : "Collapse ") + model.name(row)
                                            )
                                            .accessibilityValue("\(entry.count) tasks, \(entry.waiting) waiting")
                                    }
                                }
                                TaskRow(
                                    row: row, hovered: hover == row.uid, open: open, edit: edit,
                                    nested: entry.depth > 0, context: entry.context,
                                    select: entry.count > 0 ? { select(row.uid) } : nil,
                                    count: entry.count, waiting: entry.waiting)
                            }
                            .frame(width: 340)
                            .background(
                                Color.accentInk.opacity(entry.count > 0 ? (selected == row.uid ? 0.11 : 0.045) : 0)
                            )
                            .overlay(alignment: .leading) {
                                if selected == row.uid && entry.count > 0 {
                                    Capsule().fill(Color.accentInk).frame(width: 2, height: 26)
                                }
                            }
                            .background(
                                Color.accentInk.opacity(pinned == row.uid ? 0.14 : hover == row.uid ? 0.09 : 0)
                            )
                            .onHover { track(row.uid, $0) }
                            .onDisappear { track(row.uid, false) }
                            .accessibilityHint(entry.depth > 0 ? "Subagent level \(entry.depth)" : "")
                            .accessibilityAddTraits(pinned == row.uid || selected == row.uid ? .isSelected : [])
                            if row.uid != entries.last?.uid { divider }
                        }.id(row.uid)
                    }
                }
            }
            // Also runs when a scope change creates a new list, once that list is on screen.
            .task(id: jump) { @MainActor in
                guard let jump else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                proxy.scrollTo(jump.uid, anchor: .center)
                // Row heights are estimates until realized, so settle once after layout.
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                proxy.scrollTo(jump.uid, anchor: .center)
                finish(jump)
            }
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.06))
            .frame(height: 0.5)
            .padding(.leading, 52)
    }

    private var empty: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(Color.accentInk.opacity(0.14), lineWidth: 1).frame(width: 58, height: 58)
                Circle().stroke(Color.accentInk.opacity(0.32), lineWidth: 1).frame(width: 36, height: 36)
                Circle().fill(Color.accentInk).frame(width: 7, height: 7)
            }
            .padding(.bottom, 12)
            .accessibilityHidden(true)
            Text("All quiet")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(Color.ink)
            Text("Claude Code, Codex and Antigravity\nwill appear here.")
                .font(.system(size: 11))
                .foregroundColor(Color.muted)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
