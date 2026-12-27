import Foundation

extension Monitor {
    // Use the full snapshot so a child disappearing from Live never changes a team's cost.
    func archive(_ snapshot: SessionSnapshot) {
        guard snapshot.date.timeIntervalSince(lastArchive) >= 12 else { return }
        lastArchive = snapshot.date
        let records = snapshot.rows.filter { !$0.indexPending && !$0.id.hasPrefix("pid:") }.map { row in
            let guess = validBrief(row)?.project ?? ""
            let project = guess.isEmpty ? Self.workspaceName(row.cwd) : guess
            return WorkRow(
                id: row.uid, parent: row.parent, title: String(name(row).prefix(120)), project: project,
                summary: String(caption(row).prefix(160)), model: row.displayModel,
                start: row.started ?? row.updated, end: row.updated, status: row.phase.rawValue)
        }
        let changes = records.compactMap { current -> WorkRow? in
            var row = current
            if let previous = savedRows[row.id] ?? work.rows[row.id] {
                if row.end < previous.end { return nil }
                if row.parent == nil && previous.parent != nil && row.status != "running" {
                    row.parent = previous.parent
                }
            }
            return savedRows[row.id] != row ? row : nil
        }
        accountingQueue.async {
            do {
                let db = try WorkLedger()
                try db.save(changes)
                let state = try db.load()
                DispatchQueue.main.async {
                    for row in changes { self.savedRows[row.id] = row }
                    if self.work != state { self.work = state }
                }
            } catch { NSLog("Agent: accounting data unavailable") }
        }
    }
    static func workspaceName(_ cwd: String?) -> String {
        guard let cwd else { return "Unassigned" }
        var url = URL(fileURLWithPath: cwd)
        let generic: Set<String> = [
            "sources", "tests", "scripts", "docs", "src", "build", "outputs", "work", "repo", "swarm", "main",
            "tmp", "documents", "desktop", "roomclimate-local", "/", "",
        ]
        for _ in 0..<5 {
            let name = url.lastPathComponent
            if name == NSUserName() || name.hasPrefix("new-chat") || name.hasPrefix(".")
                || UUID(uuidString: name) != nil || Int(name) != nil
            {
                return "Unassigned"
            }
            if !generic.contains(name.lowercased()) { return String(name.prefix(64)) }
            url.deleteLastPathComponent()
        }
        return "Unassigned"
    }
    func dollars(_ id: String, team: Bool = false) -> String {
        let ids: Set<String> = team ? work.descendants(id) : [id]
        let parts = work.charges.filter { ids.contains($0.id) }
        guard !parts.isEmpty else { return "—" }
        let partial = Set(parts.map(\.id)).count < ids.count
        let amount = parts.reduce(0) { $0 + $1.amount }
        return (partial ? "≥" : "") + Charge.money(amount)
    }
    func costHint(_ row: Session) -> String {
        "API equivalent " + dollars(row.uid) + " · Team " + dollars(row.uid, team: true)
    }
    func ring(_ row: Session) -> CGFloat {
        guard costMode else { return 1.25 }
        let n = work.charges.lazy.filter { $0.id == row.uid }.reduce(0) { $0 + $1.amount }
        return n > 0 ? 1.6 + min(3, log10(1 + n * 10)) : 0.7
    }
}
