import SwiftUI

@MainActor struct Inspector: View {
    let row: Session
    let model: Monitor
    let lastSeen: Date? // set once the task is gone from the list
    let back: () -> Void
    let open: () -> Void
    let drill: (() -> Void)?

    private let span: TimeInterval = 3600

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            content(now: timeline.date)
        }
        .frame(width: 340, height: 430, alignment: .top)
    }

    private func content(now: Date) -> some View {
        let name: String? = model.name(row)
        let goal: String? = model.goal(row)
        let goalText: String = (goal ?? "").isEmpty ? "No goal yet" : (goal ?? "")
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button(action: back) { Label("Back", systemImage: "chevron.left").contentShape(Rectangle()) }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(action: open) { Label("Open", systemImage: "arrow.up.right").contentShape(Rectangle()) }
                    .disabled(lastSeen != nil)
                    .help(lastSeen == nil ? "Open this session in \(row.sourceLabel)" : "This task is no longer listed")
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.muted)
            .frame(height: 23)

            Text(name ?? row.title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.ink)
                .lineLimit(1)
                .padding(.top, 10)
            HStack(spacing: 6) {
                Circle().fill(lastSeen == nil ? row.signal : Color.muted).frame(width: 6, height: 6).accessibilityHidden(true)
                Text(lastSeen == nil ? row.phase.label : "No longer listed · last \(row.phase.label)").foregroundStyle(Color.ink)
                Text("· \(row.sourceLabel)").foregroundStyle(Color.muted)
            }
            .font(.system(size: 11))
            .padding(.top, 5)
            Text("GOAL").font(.system(size:10,weight:.medium)).tracking(1.2).foregroundStyle(Color.muted).padding(.top,18)
            Text(goalText)
                .font(.system(size: 12))
                .foregroundStyle(goalText == goal ? Color.accentInk : Color.muted)
                .lineLimit(2)
                .help(goalText)
                .padding(.top, 4)

            Spacer(minLength: 8)
            VStack(spacing: 0) {
                if let owner = model.rows.first(where:{ $0.uid == row.parent }) {
                    line("Lead", model.name(owner))
                }
                if let lastSeen { line("Last seen", lastSeen.formatted(date:.omitted,time:.standard)) }
                line("Elapsed", elapsed)
                if let start = row.started { line("Started", start.formatted(date:.omitted,time:.standard)) }
                line(row.phase == .done ? "Finished" : "Last event", row.updated.formatted(date:.omitted,time:.standard))
                if let tool = row.tool { line("Tool",tool) }
                if !row.recentTools.isEmpty {
                    line("Recent",row.recentTools.suffix(4).joined(separator:" · "))
                }
                if needsInput { line("Input", input, strong:true) }
                if lastSeen == nil && (row.phase == .running || row.tokens ?? 0 > 0) { line("Output / min", speed) }
                line("Summary", luna(now))
            }
            Spacer(minLength: 6)
            Text("LAST HOUR").font(.system(size:10,weight:.medium)).tracking(1.2).foregroundStyle(Color.muted)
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

    private func line(_ label: String, _ value: String, strong: Bool = false) -> some View {
        HStack(spacing: 12) {
            Text(label).foregroundStyle(Color.muted).frame(width: 84, alignment: .leading)
            Text(value).monospacedDigit().lineLimit(1).truncationMode(.tail)
                .foregroundStyle(strong ? row.signal : Color.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(value)
        }
        .font(.system(size: 11))
        .frame(height: 23)
        .overlay(alignment: .top) { Rectangle().fill(Color.ink.opacity(0.08)).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    private func timeBar(now: Date) -> some View {
        let origin: Date = now.addingTimeInterval(-span)
        let window = DateInterval(start: origin, end: now)
        let spans: [DateInterval] = row.intervals.compactMap { $0.intersection(with: window) }.filter { $0.duration > 0 }
        let time = Date.FormatStyle.dateTime.hour().minute()
        return VStack(spacing: 5) {
            Canvas { context, size in
                let track = CGRect(x: 0, y: size.height / 2 - 0.5, width: size.width, height: 1)
                context.fill(Path(track), with: .color(Color.ink.opacity(0.14)))
                for s in spans {
                    let w: CGFloat = max(2, size.width * CGFloat(s.duration / span))
                    let x: CGFloat = size.width * CGFloat(s.start.timeIntervalSince(origin) / span)
                    let bar = CGRect(x: min(x, size.width - w), y: size.height / 2 - 6, width: w, height: 12)
                    context.fill(Path(roundedRect: bar, cornerRadius: min(2.5, w / 2)), with: .color(Color.accentInk))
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
        .accessibilityLabel("Activity in the last hour")
        .accessibilityValue(spans.isEmpty ? "No activity" : "\(clock(spans.reduce(0.0) { $0 + $1.duration })) active")
    }

    private var elapsed: String {
        guard let lastSeen else { return row.duration }
        // Session.duration counts to now while active, so stop it at the last sighting.
        var frozen = row
        if row.phase == .running || row.attention { frozen.updated = lastSeen }
        frozen.phase = .unknown
        return frozen.duration
    }
    private var needsInput: Bool { lastSeen == nil && row.attention }
    private var input: String {
        guard needsInput else { return "Not needed" }
        return row.note.isEmpty || row.note.contains("Claude Code ·") || row.note == "Subagent" ? (row.phase == .approval ? "Approval needed" : "Waiting for you") : row.note
    }
    private var speed: String {
        guard let tokens = row.tokens else { return "—" }
        return tokens.formatted() + " tok/min"
    }
    private func luna(_ now: Date) -> String {
        // Same precedence as Monitor.goal(_:), so the source matches the goal shown.
        if model.goals[row.uid] != nil { return "Manual goal" }
        if row.goal != nil { return "Agent report" }
        guard let date = model.validBrief(row)?.date else { return model.enabled ? "Not yet" : "Off" }
        let age = "\(date.formatted(date: .omitted, time: .shortened)) · \(clock(now.timeIntervalSince(date))) ago"
        return model.enabled ? age : age + " · Off"
    }
    private func clock(_ text: String?) -> String { text ?? "—" }
    private func clock(_ value: TimeInterval?) -> String {
        guard let value else { return "—" }
        let s = max(0, Int(value))
        if s >= 3600 { return String(format: "%dh %02dm", s / 3600, s % 3600 / 60) }
        return s < 60 ? "\(s)s" : String(format: "%dm %02ds", s / 60, s % 60)
    }
}
