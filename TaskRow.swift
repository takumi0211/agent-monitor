import SwiftUI
import AppKit

struct TaskDraft: Identifiable {
    let row: Session
    let originalName: String
    let originalGoal: String
    var name: String
    var goal: String

    init(row: Session, name: String, goal: String) {
        self.row = row
        originalName = name
        originalGoal = goal
        self.name = name
        self.goal = goal
    }

    var id: String { row.uid }
    var nameChanged: Bool { Self.trim(name) != Self.trim(originalName) }
    var goalChanged: Bool { Self.trim(goal) != Self.trim(originalGoal) }
    var changed: Bool { nameChanged || goalChanged }

    private static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

// Unsaved edits, one per task. The most recently opened one is on screen.
struct TaskDrafts {
    private var items = [TaskDraft]()

    init() {}

    var current: TaskDraft? { items.last }
    subscript(id: String) -> TaskDraft? { items.first { $0.id == id } }

    mutating func prune() { items.removeAll { !$0.changed } }
    mutating func begin(_ row: Session, name: String, goal: String) {
        prune()
        items.append(remove(row.uid) ?? TaskDraft(row:row,name:name,goal:goal))
    }
    // Ignores late text field updates for a draft that was already saved or cancelled.
    mutating func update(_ draft: TaskDraft) {
        if let i = items.firstIndex(where:{ $0.id == draft.id }) { items[i] = draft }
    }
    @discardableResult mutating func remove(_ id: String) -> TaskDraft? {
        guard let i = items.firstIndex(where:{ $0.id == id }) else { return nil }
        return items.remove(at:i)
    }
}

struct TaskEditor: View {
    @Binding var draft: TaskDraft
    let listed: Bool
    let save: () -> Void
    let cancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Name & goal").font(.headline).foregroundStyle(Color.ink)
            Text(draft.originalName).font(.system(size:11)).foregroundStyle(Color.muted).lineLimit(1)
            TextField("Task name",text:$draft.name).focused($focused).onSubmit(save)
            TextField("何ができたら完了？",text:$draft.goal,axis:.vertical).lineLimit(1...3)
            if !listed {
                Text("このタスクは一覧にありません。入力内容は保存できます。").font(.system(size:11)).foregroundStyle(Color.muted)
            }
            HStack {
                Spacer()
                Button("Cancel",action:cancel)
                Button("Save",action:save).keyboardShortcut(.defaultAction)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(16)
        .frame(width:340)
        .background(RoundedRectangle(cornerRadius:17).fill(Color.white.opacity(0.035)))
        .onAppear { focused = true }
    }
}

struct TaskRow: View {
    let row: Session
    let hovered: Bool
    let open: (Session) -> Void
    let edit: (Session) -> Void
    @EnvironmentObject var model: Monitor

    private static let logos: [Provider: NSImage] = {
        var result: [Provider: NSImage] = [:]
        for p in Provider.allCases {
            let name: String = p == .agy ? "agy" : p == .claude ? "claude" : "codex"
            if let url = Bundle.main.url(forResource: name, withExtension: "png"),
               let image = NSImage(contentsOf: url) { result[p] = image }
        }
        return result
    }()

    private var live: Bool { row.phase == .running || row.attention }
    private var name: String { model.name(row) }

    private var tint: Color { row.signal }

    private var rate: String? {
        guard row.phase == .running, let n = row.tokens else { return nil }
        let count: String = n >= 1000 ? String(format: "%.1fk", Double(n) / 1000) : String(n)
        return count + " tokens/min"
    }

    private var details: String {
        var lines: [String] = [name, row.sourceLabel + " · " + row.phase.label]
        if !model.goal(row).isEmpty { lines.append(model.goal(row)) }
        if let tool = row.tool { lines.append("Tool · " + tool) }
        if let started = row.started {
            lines.append("Started " + started.formatted(date: .abbreviated, time: .shortened))
        }
        lines.append("Updated " + row.updated.formatted(date: .abbreviated, time: .shortened))
        if let cwd = row.cwd { lines.append(cwd) }
        if !row.note.isEmpty { lines.append(row.note) }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        Button { open(row) } label: {
            HStack(spacing: 12) {
                logo.frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 5) {
                    Text(name).font(.system(size: 12, weight: .medium)).foregroundColor(Color.ink)
                    HStack(spacing: 5) {
                        Text(row.sourceLabel).foregroundColor(Color.muted)
                        Circle().fill(tint).frame(width: 4, height: 4)
                        Text(row.phase.label).foregroundColor(tint)
                        if let tool = row.tool, row.attention || hovered {
                            Text("· " + tool).foregroundStyle(Color.muted)
                        }
                    }
                    .font(.system(size: 10))
                    if !model.goal(row).isEmpty {
                        Text(model.goal(row)).font(.system(size:11)).foregroundStyle(Color.accentInk)
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 5) {
                    elapsed.font(.system(size: 12).monospacedDigit()).foregroundColor(Color.ink)
                    if let rate { Text(rate).font(.system(size: 10).monospacedDigit()).foregroundColor(Color.muted) }
                }
                .fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(width: 340, height: model.goal(row).isEmpty ? 53.25 : 71.25)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.ink.opacity(hovered ? 0.06 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(details)
        .contextMenu {
            Button("Edit name & goal…") { edit(row) }
            if model.names[row.uid] != nil || model.goals[row.uid] != nil {
                Button("Use automatic summary") { model.rename(row,to:""); model.setGoal(row,"") }
            }
            Button("Copy session ID") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(row.id,forType:.string)
            }
        }
    }

    @ViewBuilder private var logo: some View {
        if let image = Self.logos[row.provider] { Image(nsImage: image).resizable().scaledToFit() }
        else { Circle().stroke(Color.muted, lineWidth: 1) }
    }

    @ViewBuilder private var elapsed: some View {
        if live { TimelineView(.periodic(from: .now, by: 1)) { _ in Text(row.duration) } }
        else { Text(row.duration) }
    }
}
