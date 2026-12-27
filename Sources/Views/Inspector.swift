import SwiftUI

@MainActor struct Inspector: View {
    let row: Session
    let model: Monitor
    let lastSeen: Date?  // set once the task is gone from the list
    let back: () -> Void
    let open: () -> Void
    let drill: (() -> Void)?

    private let span = ActivityWindow.span

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            content(now: timeline.date)
        }
        .frame(width: 340, height: 430, alignment: .top)
    }

    private func content(now: Date) -> some View {
        let goal: String = model.goal(row)
        let goalText: String = goal.isEmpty ? "No goal yet" : goal
        let fields: [Field] = self.fields(now)
        // The panel height is fixed and the subagents button costs about two rows.
        let rowHeight: CGFloat = fields.count + (drill == nil ? 0 : 2) > 8 ? 16 : 19
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button(action: back) { Label("Back", systemImage: "chevron.left").contentShape(Rectangle()) }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(action: open) { Label("Open", systemImage: "arrow.up.right").contentShape(Rectangle()) }
                    .disabled(lastSeen != nil)
                    .help(
                        lastSeen == nil
                            ? "Open this session in \(row.sourceLabel)" : "This task is no longer listed")
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.muted)
            .frame(height: 23)

            Text(model.name(row))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .padding(.top, 10)
            HStack(spacing: 6) {
                Circle().fill(lastSeen == nil ? row.signal : Color.muted).frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text(lastSeen == nil ? row.phase.label : "No longer listed · last \(row.phase.label)")
                    .foregroundStyle(Color.ink)
                Text("· \(row.sourceLabel)").foregroundStyle(Color.muted)
                if let model = row.model { Text(model).foregroundStyle(Color.accentInk).lineLimit(1).help(model) }
            }
            .font(.system(size: 11))
            .padding(.top, 5)
            if let activity = model.validBrief(row)?.activity, !activity.isEmpty {
                Text(activity).font(.system(size: 11)).foregroundStyle(Color.ink).lineLimit(1).help(activity)
                    .padding(.top, 5)
            }
            Text("GOAL").font(.system(size: 10, weight: .medium)).tracking(1.2).foregroundStyle(Color.muted)
                .padding(.top, 8)
            Text(goalText)
                .font(.system(size: 12))
                .foregroundStyle(goal.isEmpty ? Color.muted : Color.accentInk)
                .lineLimit(2)
                .help(goalText)
                .padding(.top, 4)

            TokenStrip(totals: row.totals, scope: "This session").padding(.top, 8)
            HStack(spacing: 5) {
                Text("Self").foregroundStyle(Color.muted)
                Text(model.dollars(row.uid))
                Spacer()
                Text("Team").foregroundStyle(Color.muted)
                Text(model.dollars(row.uid, team: true))
                Spacer()
                Text("Hit").foregroundStyle(Color.muted)
                Text(cacheHit)
            }.font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Color.accentInk)
                .padding(.top, 7).lineLimit(1).minimumScaleFactor(0.7)
                .help(
                    "API equivalent · Codex allocated by model and day · ≥ incomplete · Hit = cache reads / all input"
                )
            Spacer(minLength: 6)
            ScrollView {
                VStack(spacing: 0) { ForEach(fields) { line($0, height: rowHeight) } }
            }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: CGFloat(fields.count) * rowHeight)
            Spacer(minLength: 6)
            Text("LAST 24H").font(.system(size: 10, weight: .medium)).tracking(1.2).foregroundStyle(Color.muted)
            timeBar(now: now)
            if let drill {
                Button(action: drill) {
                    HStack {
                        Text("View subagents")
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Color.muted)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.ink)
                    .frame(height: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
            }
        }
        .frame(width: 340, height: 430, alignment: .topLeading)
    }

    private struct Field: Identifiable {
        let label: String
        let value: String
        var strong = false
        var id: String { label }
    }

    private var cacheHit: String {
        guard let input = row.totals.input, let cached = row.totals.cached, input + cached > 0 else { return "—" }
        return String(format: "%.1f%%", 100 * Double(cached) / Double(input + cached))
    }
    private func fields(_ now: Date) -> [Field] {
        func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .standard) }
        var result = [Field]()
        if let owner = model.rows.first(where: { $0.uid == row.parent }) {
            result.append(Field(label: "Lead", value: model.name(owner)))
        }
        if let lastSeen { result.append(Field(label: "Last seen", value: time(lastSeen))) }
        if row.indexPending { result.append(Field(label: "Source", value: "Live process · index pending")) }
        if model.work.rows[row.uid] != nil {
            let project = model.work.project(row.uid)
            result.append(Field(label: "Project", value: project))
        }
        result.append(Field(label: "Elapsed", value: elapsed))
        if let start = row.started { result.append(Field(label: "Started", value: time(start))) }
        result.append(Field(label: row.phase == .done ? "Finished" : "Last event", value: time(row.updated)))
        if let tool = row.tool { result.append(Field(label: "Tool", value: tool)) }
        if !row.recentTools.isEmpty {
            result.append(Field(label: "Recent", value: row.recentTools.suffix(4).joined(separator: " · ")))
        }
        if lastSeen == nil && row.attention { result.append(Field(label: "Input", value: input, strong: true)) }
        if lastSeen == nil && (row.phase == .running || row.tokens ?? 0 > 0) {
            result.append(Field(label: "Output rate", value: speed))
        }
        result.append(Field(label: "Summary", value: luna(now)))
        return result
    }

    private func line(_ field: Field, height: CGFloat) -> some View {
        HStack(spacing: 12) {
            Text(field.label).foregroundStyle(Color.muted).frame(width: 84, alignment: .leading)
            Text(field.value).monospacedDigit().lineLimit(1).truncationMode(.tail)
                .foregroundStyle(field.strong ? row.signal : Color.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(field.value)
        }
        .font(.system(size: 11))
        .frame(height: height)
        .overlay(alignment: .top) { Rectangle().fill(Color.ink.opacity(0.08)).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    private func timeBar(now: Date) -> some View {
        let origin: Date = now.addingTimeInterval(-span)
        let spans = ActivityWindow.merge(row.intervals, endingAt: now)
        let time = Date.FormatStyle.dateTime.hour().minute()
        return VStack(spacing: 5) {
            Canvas { context, size in
                let track = CGRect(x: 0, y: size.height / 2 - 0.5, width: size.width, height: 1)
                context.fill(Path(track), with: .color(Color.ink.opacity(0.14)))
                for s in spans {
                    let w: CGFloat = max(2, size.width * CGFloat(s.duration / span))
                    let x: CGFloat = size.width * CGFloat(s.start.timeIntervalSince(origin) / span)
                    let bar = CGRect(x: min(x, size.width - w), y: size.height / 2 - 6, width: w, height: 12)
                    context.fill(
                        Path(roundedRect: bar, cornerRadius: min(2.5, w / 2)), with: .color(Color.accentInk))
                }
            }
            .frame(height: 18)
            HStack {
                Text(origin, format: time)
                Spacer()
                Text(now.addingTimeInterval(-span / 2), format: time)
                Spacer()
                Text(now, format: time)
            }
            .font(.system(size: 10)).monospacedDigit().foregroundStyle(Color.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Activity in the last 24 hours")
        .accessibilityValue(
            spans.isEmpty ? "No activity" : "\(clock(spans.reduce(0.0) { $0 + $1.duration })) active")
    }

    private var elapsed: String { row.duration(at: lastSeen ?? Date()) }
    private var input: String {
        row.note.isEmpty || row.note.contains("Claude Code ·") || row.note == "Subagent"
            ? (row.phase == .approval ? "Approval needed" : "Waiting for you") : row.note
    }
    private var speed: String {
        guard let tokens = row.tokens else { return "—" }
        return OutputRate.formatted(tokens) + " token/s"
    }
    private func luna(_ now: Date) -> String {
        guard let date = model.validBrief(row)?.date else { return model.enabled ? "Not yet" : "Off" }
        let age = "\(date.formatted(date: .omitted, time: .shortened)) · \(clock(now.timeIntervalSince(date))) ago"
        return model.enabled ? age : age + " · Off"
    }
    private func clock(_ value: TimeInterval) -> String {
        let s = max(0, Int(value))
        if s >= 3600 { return String(format: "%dh %02dm", s / 3600, s % 3600 / 60) }
        return s < 60 ? "\(s)s" : String(format: "%dm %02ds", s / 60, s % 60)
    }
}
