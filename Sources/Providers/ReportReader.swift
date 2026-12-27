import Foundation

private struct AgentReport: Decodable {
    let provider: String
    let id: String
    let parent: String?
    let name: String?
    let goal: String?
    let tool: String?
    let state: String?
    let reason: String?
    let updated: Double
    // Absent in files written by older versions, which have only whole-second `updated`.
    let stateUpdated: Double?
    let toolUpdated: Double?
    let reasonUpdated: Double?
}

// Each field expires on its own. While a turn is open, ordinary log output does not supersede a report;
// a new turn does. Once the log shows a wait or an end, only a report made after that counts.
private func isFresh(_ stamp: Double?, _ report: AgentReport, _ row: Session, now: Date) -> Bool {
    let time = stamp ?? report.updated
    guard (0...120).contains(now.timeIntervalSince1970 - time) else { return false }
    if row.phase == .running || row.phase == .unknown, let started = row.started?.timeIntervalSince1970 {
        return time >= (stamp == nil ? started.rounded(.down) : started)
    }
    // Without a known turn start, a report cannot be tied to the current turn.
    return time > row.updated.timeIntervalSince1970
}

private func reportKey(_ provider: Provider, _ rawID: String) -> String? {
    let uid = String(rawID.suffix(36))
    guard UUID(uuidString: uid) != nil else { return nil }
    return (provider == .agy ? "agy" : provider == .claude ? "claude" : "codex") + "-" + uid.lowercased()
}

private func reportText(_ value: String?) -> String? {
    guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
    return text
}

private func loadReports(_ directory: URL?) -> [String: AgentReport] {
    let fm = FileManager.default
    guard
        let folder = directory
            ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Agent/Reports", isDirectory: true),
        let files = try? fm.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
    else { return [:] }
    var reports: [String: AgentReport] = [:]
    for file in files where file.pathExtension.lowercased() == "json" {
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
            info.isRegularFile == true, (info.fileSize ?? 0) <= 65_536,
            let data = try? Data(contentsOf: file),
            let report = try? JSONDecoder().decode(AgentReport.self, from: data)
        else { continue }
        let key = file.deletingPathExtension().lastPathComponent.lowercased()
        guard key == "\(report.provider)-\(report.id)".lowercased() else { continue }
        if let old = reports[key], old.updated >= report.updated { continue }
        reports[key] = report
    }
    return reports
}

func mergeReports(_ rows: [Session], now: Date, directory: URL? = nil) -> [Session] {
    let reports = loadReports(directory)
    guard !reports.isEmpty else { return rows }
    var result = rows
    var indexByKey: [String: Int] = [:]
    for (i, row) in rows.enumerated() {
        if let key = reportKey(row.provider, row.id), indexByKey[key] == nil { indexByKey[key] = i }
    }
    var proposed: [String: String] = [:]
    for (key, i) in indexByKey {
        guard let report = reports[key] else { continue }
        if let name = reportText(report.name) { result[i].title = name }
        if let goal = reportText(report.goal) { result[i].goal = goal }
        if let parent = reportText(report.parent),
            let p = indexByKey[parent.lowercased().replacingOccurrences(of: ":", with: "-")]
        {
            proposed[rows[i].uid] = rows[p].uid
        }
        report.applyActivity(to: &result[i], at: now)
    }
    guard !proposed.isEmpty else { return result }
    // Detach every replaced edge first so a valid reparenting is order independent.
    var parents: [String: String] = [:]
    for row in rows where proposed[row.uid] == nil { parents[row.uid] = row.parent }
    func link(_ id: String, to parent: String) {
        var visited = Set([id])
        var cursor: String? = parent
        while let node = cursor {
            guard visited.insert(node).inserted else { return }
            cursor = parents[node]
        }
        parents[id] = parent
    }
    for (id, parent) in proposed.sorted(by: { $0.key < $1.key }) {
        link(id, to: parent)
    }
    for i in result.indices where proposed[result[i].uid] != nil {
        let id = rows[i].uid
        if parents[id] == nil, let previous = rows[i].parent { link(id, to: previous) }
        result[i].parent = parents[id]
    }
    return result
}

extension AgentReport {
    fileprivate func applyActivity(to row: inout Session, at now: Date) {
        let source = row
        var ignoredThrough: Double = -.infinity
        if let state, let phase = Phase(rawValue: state),
            isFresh(stateUpdated, self, source, now: now)
        {
            // Never demote an approval. Suppress details bundled with a conflicting
            // state, but allow a later standalone reason to explain the wait.
            if source.attention && phase.rank > source.phase.rank {
                ignoredThrough = stateUpdated ?? updated
            } else {
                row.phase = phase
            }
        }
        if let tool = reportText(tool), (toolUpdated ?? updated) > ignoredThrough,
            isFresh(toolUpdated, self, source, now: now),
            !source.attention || source.tool == nil
        {
            row.tool = tool
        }
        if let reason = reportText(reason), (reasonUpdated ?? updated) > ignoredThrough,
            isFresh(reasonUpdated, self, source, now: now)
        {
            row.note = reason
        }
    }
}
