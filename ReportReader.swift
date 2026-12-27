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

private func reportUID(_ row: Session) -> String { row.provider.rawValue + row.id }

private func needsAttention(_ phase: Phase) -> Bool { phase == .waiting || phase == .approval }

// Each field expires on its own. While a turn is open, ordinary log output does not supersede a report;
// a new turn does. Once the log shows a wait or an end, only a report made after that counts.
private func isFresh(_ stamp: Double?, _ report: AgentReport, _ row: Session, now: Date) -> Bool {
    let time = stamp ?? report.updated
    guard abs(now.timeIntervalSince1970 - time) <= 120 else { return false }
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
    guard let folder = directory ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Agent/Reports", isDirectory: true),
          let files = try? fm.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return [:] }
    var reports: [String: AgentReport] = [:]
    for file in files where file.pathExtension.lowercased() == "json" {
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, (info.fileSize ?? 0) <= 65_536,
              let data = try? Data(contentsOf: file),
              let report = try? JSONDecoder().decode(AgentReport.self, from: data) else { continue }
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
    var parents: [String: String] = [:]
    for row in rows { if let parent = row.parent { parents[reportUID(row)] = parent } }
    for (key, i) in indexByKey.sorted(by: { $0.value < $1.value }) {
        guard let report = reports[key] else { continue }
        if let name = reportText(report.name) { result[i].title = name }
        if let goal = reportText(report.goal) { result[i].goal = goal }
        if let parent = reportText(report.parent),
           let p = indexByKey[parent.lowercased().replacingOccurrences(of: ":", with: "-")] {
            // 祖先をたどり、自分に戻る親は採用しない
            var seen: Set<String> = []
            let own = reportUID(rows[i]), owner = reportUID(rows[p])
            var cursor: String? = owner
            while let c = cursor, c != own, seen.insert(c).inserted { cursor = parents[c] }
            if cursor == nil { result[i].parent = owner; parents[own] = owner }
        }
        let row = rows[i]
        if let state = report.state, let phase = Phase(rawValue: state),
           isFresh(report.stateUpdated, report, row, now: now) {
            // A wait recorded in the log must stay visible until the log itself resolves it.
            if needsAttention(row.phase), !needsAttention(phase) { continue }
            result[i].phase = phase
        }
        if let tool = reportText(report.tool), isFresh(report.toolUpdated, report, row, now: now) {
            result[i].tool = tool
        }
        if let reason = reportText(report.reason), isFresh(report.reasonUpdated, report, row, now: now) {
            result[i].note = reason
        }
    }
    return result
}
