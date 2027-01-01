import AppKit
import SwiftUI

struct TaskEditor: View {
    @Binding var draft: TaskDraft
    let listed: Bool
    let save: () -> Void
    let cancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(draft.row.sourceTitle == nil ? "Name & goal" : "Thread goal").font(.headline).foregroundStyle(
                Color.ink)
            Text(draft.originalName).font(.system(size: 11)).foregroundStyle(Color.muted).lineLimit(1)
            if draft.row.sourceTitle == nil {
                TextField("Task name", text: $draft.name).focused($focused).onSubmit(save)
            }
            TextField("何ができたら完了？", text: $draft.goal, axis: .vertical).lineLimit(1...3)
            if !listed {
                Text("このタスクは一覧にありません。入力内容は保存できます。").font(.system(size: 11)).foregroundStyle(Color.muted)
            }
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                Button("Save", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(16)
        .frame(width: 340)
        .background(RoundedRectangle(cornerRadius: 17).fill(Color.white.opacity(0.035)))
        .onAppear { focused = true }
    }
}

struct TaskRow: View {
    let row: Session
    let hovered: Bool
    let open: (Session) -> Void
    let edit: (Session) -> Void
    let nested: Bool
    let context: Bool
    let select: (() -> Void)?
    let count: Int
    let waiting: Int
    @EnvironmentObject var model: Monitor

    private var live: Bool { row.phase == .running || row.attention }
    private var name: String { model.name(row) }

    private var tint: Color { row.signal }

    private var rate: String? {
        guard row.phase == .running, let n = row.tokens else { return nil }
        return OutputRate.formatted(n) + " token/s"
    }

    private var details: String {
        var lines: [String] = [name, row.sourceLabel + " · " + row.phase.label]
        if !model.caption(row).isEmpty { lines.append(model.caption(row)) }
        if let name = row.model { lines.append("Model · " + name) }
        if row.title != name { lines.append(row.title) }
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
        HStack(spacing: 0) {
            Button {
                if let select { select() } else { open(row) }
            } label: {
                HStack(spacing: nested ? 8 : 10) {
                    ProviderMark(provider: row.provider).frame(width: nested ? 18 : 22, height: nested ? 18 : 22)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(name).font(.system(size: 12, weight: count > 0 ? .semibold : .medium)).foregroundColor(
                            Color.ink)
                        HStack(spacing: 5) {
                            Text(row.displayModel).foregroundColor(Color.muted).truncationMode(.tail)
                            Circle().fill(tint).frame(width: 4, height: 4)
                            Text(context ? "Parent" : row.phase.label).foregroundColor(context ? Color.muted : tint)
                                .layoutPriority(2)
                            if count > 0 && nested && waiting == 0 {
                                Label(String(count), systemImage: "arrow.turn.down.right")
                                    .labelStyle(.titleAndIcon)
                                    .foregroundStyle(Color.accentInk)
                                    .accessibilityLabel("\(count) subagents")
                                    .fixedSize()
                            } else if count > 0 {
                                Text(
                                    waiting > 0
                                        ? "· \(waiting) waiting"
                                        : (count == 1 ? "· 1 subagent" : "· \(count) subagents")
                                )
                                .foregroundStyle(waiting > 0 ? Color.orange : Color.accentInk).layoutPriority(2)
                            } else if let tool = row.tool, row.attention || hovered {
                                Text("· " + tool).foregroundStyle(Color.muted).layoutPriority(1)
                            }
                        }
                        .font(.system(size: 10))
                        if !context && !model.caption(row).isEmpty {
                            Text(model.caption(row)).font(.system(size: 11)).foregroundStyle(Color.accentInk)
                        }
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 5) {
                        if !context { elapsed.font(.system(size: 12).monospacedDigit()).foregroundColor(Color.ink) }
                        if let rate, count == 0 {
                            Text(rate).font(.system(size: 10).monospacedDigit()).foregroundColor(Color.muted)
                        }
                    }
                    .fixedSize()
                }
                .padding(.leading, count > 0 ? 1 : 10)
                .padding(.trailing, count > 0 ? 2 : 10)
                .frame(maxWidth: .infinity)
                .frame(height: context || model.caption(row).isEmpty ? 53.25 : 71.25)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(details)
            .opacity(context ? 0.7 : 1)
            if count > 0 && !context {
                Button {
                    open(row)
                } label: {
                    Image(systemName: "info.circle").font(.system(size: 13)).foregroundStyle(Color.muted)
                        .frame(width: 27, height: 40).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Task details").accessibilityLabel("Details for " + name)
            }
        }
        .contextMenu {
            Button(row.sourceTitle == nil ? "Edit name & goal…" : "Edit goal…") { edit(row) }
            if model.names[row.uid] != nil || model.goals[row.uid] != nil {
                Button("Use automatic summary") {
                    model.rename(row, to: "")
                    model.setGoal(row, "")
                }
            }
            Button("Copy session ID") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(row.id, forType: .string)
            }
        }
    }

    @ViewBuilder private var elapsed: some View {
        if live {
            TimelineView(.periodic(from: .now, by: 1)) { _ in Text(row.duration) }
        } else {
            Text(row.duration)
        }
    }
}
