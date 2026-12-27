import SwiftUI

struct TaskList: View {
    let rows: [Session]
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
        if rows.isEmpty { empty } else { list }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(rows, id: \.uid) { row in
                        // One view per element lets the lazy stack resolve offscreen targets.
                        VStack(spacing: 0) {
                            TaskRow(row: row, hovered: hover == row.uid, open: open, edit: edit)
                                .background(
                                    Color.accentInk.opacity(pinned == row.uid ? 0.14 : hover == row.uid ? 0.09 : 0)
                                )
                                .onHover { track(row.uid, $0) }
                                .onDisappear { track(row.uid, false) }
                                .accessibilityAddTraits(pinned == row.uid ? .isSelected : [])
                            if row.uid != rows.last?.uid { divider }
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
