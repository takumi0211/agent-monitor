import Foundation

/// A single polling cycle. Keep provider I/O and reconciliation off the UI thread.
struct SessionSnapshot {
    static let doneRetention: TimeInterval = 600
    let date: Date
    let rows: [Session]
    let agyUnavailable: Bool

    // Visibility is independent of the provider history used for Activity and routing.
    var visibleTasks: [Session] {
        rows.filter { row in
            switch row.phase {
            case .running, .waiting, .approval: return true
            case .done: return date.timeIntervalSince(row.updated) < Self.doneRetention
            case .failed, .idle, .unknown: return date.timeIntervalSince(row.updated) < 300
            }
        }
    }

    static func read(
        at date: Date, links: [String: String], excerpts: Bool = false, launchers: [String: String] = [:]
    ) -> Self {
        let agy = scanAgy(now: date)
        let indexed = readClaude(now: date) + readCodex(now: date) + agy.rows
        var sessions = LiveCLI.overlay(
            indexed, agy: LiveCLI.scan(excerpts: excerpts), now: date, excerpts: excerpts)
        for i in sessions.indices where sessions[i].pid == nil && sessions[i].codexLauncher == nil {
            sessions[i].codexLauncher = launchers[sessions[i].uid]
        }
        return Self(
            date: date, rows: reconcile(sessions, at: date, links: links),
            agyUnavailable: !agy.failed.isEmpty)
    }

    static func reconcile(
        _ sessions: [Session], at date: Date, links: [String: String],
        reports: URL? = nil
    ) -> [Session] {
        // Resolve duplicates before reading overrides so reports target the surviving row.
        let newest = Dictionary(
            sessions.map { ($0.uid, $0) },
            uniquingKeysWith: {
                $0.updated >= $1.updated ? $0 : $1
            })
        let threads = Dictionary(
            newest.values.filter { $0.provider == .codex }.map { ($0.id.lowercased(), $0.uid) },
            uniquingKeysWith: { a, _ in a })
        let rows = newest.values.sorted { $0.uid < $1.uid }.map { session -> Session in
            var row = session
            row.nativeParent = session.parent
            if row.parent == nil, let parent = links[row.uid], parent != row.uid {
                row.parent = parent
            }
            if row.parent == nil, row.provider != .codex, let launcher = session.codexLauncher {
                row.parent = threads[launcher.lowercased()]
            }
            return row
        }
        return mergeReports(rows, now: date, directory: reports).sorted(by: precedes)
    }

    // Tie-break on stable IDs so concurrent starts don't reorder the list every refresh.
    private static func precedes(_ lhs: Session, _ rhs: Session) -> Bool {
        let a = min(lhs.phase.rank, 3)
        let b = min(rhs.phase.rank, 3)
        if a != b { return a < b }
        if a < 3 {
            let x = lhs.started ?? lhs.updated
            let y = rhs.started ?? rhs.updated
            if x != y { return x < y }
        } else if lhs.updated != rhs.updated {
            return lhs.updated > rhs.updated
        }
        return lhs.uid < rhs.uid
    }
}
