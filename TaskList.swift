import SwiftUI

struct TaskList: View {
    let rows: [Session]
    let open: (Session) -> Void
    let edit: (Session) -> Void

    @Binding var hover: String?
    let jump: String?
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
                LazyVStack(spacing:0) {
                    ForEach(rows,id:\.uid) { row in
                        TaskRow(row:row,open:open,edit:edit)
                            .background(Color.accentInk.opacity(hover == row.uid || (hover == nil && jump == row.uid) ? 0.09 : 0))
                            .onHover { inside in
                                if inside { hover = row.uid } else if hover == row.uid { hover = nil }
                            }
                            .id(row.uid)
                        if row.uid != rows.last?.uid { divider }
                    }
                }
            }.onChange(of:jump,initial:true) { _, target in
                if let target,hover == nil { proxy.scrollTo(target,anchor:.center) }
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
