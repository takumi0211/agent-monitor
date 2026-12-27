import Foundation

/// Bridge temporary provider outages and app restarts without saving process arguments.
struct LauncherCache {
    private static let key = "observedCodexLaunchersV2"
    private struct Link: Codable, Equatable {
        let thread: String
        let expires: Date
    }
    private let settings: UserDefaults
    init(_ settings: UserDefaults) { self.settings = settings }

    private var records: [String: Link] {
        guard let data = settings.data(forKey: Self.key) else { return [:] }
        return (try? JSONDecoder().decode([String: Link].self, from: data)) ?? [:]
    }

    func links(at date: Date) -> [String: String] {
        records.filter { $0.value.expires > date }.mapValues(\.thread)
    }

    func update(_ snapshot: SessionSnapshot) {
        let old = records
        let now = snapshot.date
        var next = old.filter { $0.value.expires > now }
        for row in snapshot.rows where row.provider != .codex {
            guard let thread = row.codexLauncher else {
                if row.pid != nil { next[row.uid] = nil }
                continue
            }
            // Restored rows never renew their own timeout.
            let expires = min(row.updated, now).addingTimeInterval(SessionSnapshot.doneRetention)
            if row.pid == nil {
                if expires <= now { next[row.uid] = nil }
                continue
            }
            guard row.nativeParent == nil,
                row.parent?.lowercased() == (Provider.codex.rawValue + thread).lowercased()
            else { continue }
            let deadline = now.addingTimeInterval(SessionSnapshot.doneRetention)
            if let link = next[row.uid], link.thread == thread,
                link.expires.timeIntervalSince(now) > SessionSnapshot.doneRetention - 30
            {
                continue
            }
            next[row.uid] = Link(thread: thread, expires: deadline)
        }
        if next != old { settings.set(try? JSONEncoder().encode(next), forKey: Self.key) }
    }
}
