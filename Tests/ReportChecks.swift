import Foundation

private func check(_ condition: Bool, _ message: String) throws {
    guard condition else {
        throw NSError(domain: "ReportChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

@main struct ReportChecks {
    static let id = "11111111-2222-3333-4444-555555555555"
    static let other = "66666666-7777-8888-9999-aaaaaaaaaaaa"
    static let base = 1_800_000_000.0

    static func main() {
        guard CommandLine.arguments.count == 2 else {
            print("usage: report-check PATH_TO_AGENT_REPORT")
            exit(64)
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "report-check-" + UUID().uuidString)
        // The tool resolves Application Support through this variable, so real reports are never touched.
        setenv("CFFIXED_USER_HOME", root.path, 1)
        var failure: Error?
        do {
            try parenting(root.appendingPathComponent("parenting"))
            try reader(root.appendingPathComponent("reader"))
            try tool(URL(fileURLWithPath: CommandLine.arguments[1]), root)
        } catch { failure = error }
        try? FileManager.default.removeItem(at: root)
        if let failure {
            print("FAIL:", failure.localizedDescription)
            exit(1)
        }
        print("Report checks OK")
    }

    static func save(_ folder: URL, _ fields: [String: Any]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let report = fields.merging(["provider": "codex", "id": id]) { value, _ in value }
        try JSONSerialization.data(withJSONObject: report)
            .write(to: folder.appendingPathComponent("codex-\(fields["id"] as? String ?? id).json"))
    }

    // Times are offsets in seconds from `base`.
    static func row(_ phase: Phase, started: Double?, updated: Double) -> Session {
        Session(
            id: id, provider: .codex, title: "Log title", phase: phase,
            started: started.map { Date(timeIntervalSince1970: base + $0) },
            updated: Date(timeIntervalSince1970: base + updated), note: "log", tool: "exec")
    }

    static func merge(_ folder: URL, _ row: Session, at offset: Double) -> Session {
        mergeReports([row], now: Date(timeIntervalSince1970: base + offset), directory: folder)[0]
    }

    static func parenting(_ folder: URL) throws {
        let now = Date()
        var a = row(.running, started: 0, updated: 1)
        let b = Session(id: other, provider: .codex, title: "B", phase: .running, updated: now)
        let c = Session(id: UUID().uuidString, provider: .claude, title: "C", phase: .running, updated: now)
        a.parent = b.uid
        try save(folder, ["id": a.id, "parent": "claude:" + c.id, "updated": base])
        try save(folder, ["id": b.id, "parent": "codex:" + a.id, "updated": base])
        for rows in [[b, a, c], [a, b, c]] {
            let result = mergeReports(rows, now: now, directory: folder)
            try check(result.first { $0.id == id }?.parent == c.uid, "move A under C")
            try check(result.first { $0.id == other }?.parent == a.uid, "move B under A")
        }
        try save(folder, ["id": a.id, "parent": "codex:" + b.id, "updated": base])
        for rows in [[b, a], [a, b]] {
            let result = mergeReports(rows, now: now, directory: folder)
            try check(result.compactMap(\.parent) == [b.uid], "stable cycle rejection")
        }
    }

    static func reader(_ folder: URL) throws {
        // Turn starts at 0, report at 10.5, ordinary output at 11.
        try save(
            folder,
            [
                "state": "waiting", "tool": "Read", "reason": "Need key", "name": "Named", "goal": "Ship",
                "updated": Int(base) + 10, "stateUpdated": base + 10.5,
                "toolUpdated": base + 10.5, "reasonUpdated": base + 10.5,
            ])
        var got = merge(folder, row(.running, started: 0, updated: 11), at: 12)
        try check(
            got.phase == .waiting && got.tool == "Read" && got.note == "Need key",
            "ordinary output must not invalidate a report")

        got = merge(folder, row(.running, started: 10.8, updated: 11), at: 12)
        try check(
            got.phase == .running && got.tool == "exec" && got.note == "log", "a new turn must drop the report")
        try check(got.title == "Named" && got.goal == "Ship", "name and goal must outlive the turn")

        for phase in [Phase.done, .failed, .idle] {
            got = merge(folder, row(phase, started: 0, updated: 11), at: 12)
            try check(got.phase == phase && got.tool == "exec" && got.note == "log", "\(phase) in the log must win")
        }
        got = merge(folder, row(.done, started: 0, updated: 10.2), at: 12)
        try check(got.phase == .waiting, "a report made after the end must apply, with sub-second order")
        got = merge(folder, row(.approval, started: 0, updated: 11), at: 12)
        try check(got.phase == .approval && got.note == "log", "a later wait in the log must win")
        got = merge(folder, row(.waiting, started: 0, updated: 10), at: 12)
        try check(got.note == "Need key", "a newer report may explain a wait in the log")

        got = merge(folder, row(.running, started: 0, updated: 129), at: 130)
        try check(got.phase == .waiting, "a report must remain valid within 120 seconds")
        got = merge(folder, row(.running, started: 0, updated: 130), at: 131)
        try check(got.phase == .running && got.note == "log", "a report must expire after 120 seconds")
        got = merge(folder, row(.running, started: nil, updated: 11), at: 12)
        try check(got.phase == .running, "an unknown turn start must not accept an older report")
        got = merge(folder, row(.running, started: nil, updated: 10), at: 12)
        try check(got.phase == .waiting, "an unknown turn start must accept a newer report")

        // Fields expire independently.
        try save(
            folder,
            [
                "state": "waiting", "tool": "Read", "reason": "Old", "updated": Int(base),
                "stateUpdated": base, "toolUpdated": base + 200, "reasonUpdated": base,
            ])
        got = merge(folder, row(.running, started: -10, updated: 201), at: 202)
        try check(
            got.phase == .running && got.tool == "Read" && got.note == "log", "a fresh tool must not revive a state"
        )

        // A log wait is not hidden by a newer non-wait report.
        try save(
            folder,
            [
                "state": "running", "reason": "Compiling", "updated": Int(base) + 10,
                "stateUpdated": base + 10, "reasonUpdated": base + 10,
            ])
        got = merge(folder, row(.approval, started: 0, updated: 5), at: 12)
        try check(got.phase == .approval && got.note == "log", "a log wait must stay visible")

        try save(
            folder,
            [
                "state": "waiting", "updated": base + 11, "tool": "Other",
                "stateUpdated": base + 11, "toolUpdated": base + 12,
                "reason": "Review", "reasonUpdated": base + 12,
            ])
        got = merge(folder, row(.approval, started: 0, updated: 10), at: 13)
        try check(
            got.phase == .approval && got.tool == "exec" && got.note == "Review",
            "a report must preserve the native approval and the correct tool")
        var missing = row(.approval, started: 0, updated: 10)
        missing.tool = nil
        got = merge(folder, missing, at: 13)
        try check(got.tool == "Other", "a later report can fill in a missing tool")
        got = merge(folder, missing, at: 10)
        try check(got.tool == nil && got.note == "log", "reject future reports")

        // Legacy files have only a truncated timestamp shared by all fields.
        try save(folder, ["state": "waiting", "tool": "Read", "reason": "Legacy", "updated": Int(base) + 10])
        got = merge(folder, row(.running, started: 10.4, updated: 11), at: 12)
        try check(got.phase == .waiting && got.tool == "Read" && got.note == "Legacy", "legacy report must apply")
        got = merge(folder, row(.running, started: 11.2, updated: 12), at: 12)
        try check(got.phase == .running, "legacy report must end with its turn")
        got = merge(folder, row(.running, started: 0, updated: 11), at: 131)
        try check(got.phase == .running, "legacy report must expire")
    }

    static func tool(_ binary: URL, _ root: URL) throws {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try check(support.path.contains(root.lastPathComponent), "storage is not isolated: \(support.path)")
        let folder = support.appendingPathComponent("Agent/Reports")

        func run(_ arguments: String...) throws -> [String: Any] {
            let process = Process()
            process.executableURL = binary
            process.arguments = ["--provider", "codex", "--id", id] + arguments
            process.environment = ProcessInfo.processInfo.environment
                .merging(["CFFIXED_USER_HOME": root.path]) { _, new in new }
            try process.run()
            process.waitUntilExit()
            try check(process.terminationStatus == 0, "agent-report failed: \(arguments)")
            let data = try Data(contentsOf: folder.appendingPathComponent("codex-\(id).json"))
            return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        }
        // Rounded to milliseconds, since JSON number parsing may differ in the last bit.
        func time(_ report: [String: Any], _ key: String) -> Double {
            ((report[key] as? Double ?? -1) * 1000).rounded() / 1000
        }

        // Upgrade a legacy file with an hour-old wait by reporting only a tool.
        let begin = Date().timeIntervalSince1970.rounded(.down)
        let old = Int(begin) - 3600
        try save(folder, ["state": "waiting", "reason": "Old", "updated": old])
        var report = try run("--tool", "Read")
        try check(
            time(report, "stateUpdated") == Double(old) && time(report, "reasonUpdated") == Double(old),
            "tool-only update must keep the old state and reason times")
        try check(time(report, "toolUpdated") >= begin, "tool time must advance")
        try check(report["updated"] as? Int == old, "older readers must not see the state as new")
        var session = Session(
            id: id, provider: .codex, title: "Log", phase: .running,
            started: Date(timeIntervalSince1970: begin - 7200), updated: Date())
        session = mergeReports([session], now: Date(), directory: folder)[0]
        try check(session.phase == .running && session.tool == "Read", "tool-only update revived an old wait")

        let toolTime = time(report, "toolUpdated")
        report = try run("--name", "Named", "--goal", "Ship", "--parent", "codex:" + other)
        try check(
            time(report, "toolUpdated") == toolTime && report["updated"] as? Int == old,
            "metadata must not advance any time")

        report = try run("--reason", "New")
        try check(
            time(report, "reasonUpdated") >= toolTime && time(report, "stateUpdated") == Double(old)
                && time(report, "toolUpdated") == toolTime, "reason must be timed alone")

        report = try run("--state", "running")
        try check(
            time(report, "stateUpdated") >= begin && time(report, "toolUpdated") == toolTime,
            "state must be timed alone")
        try check(report["reason"] == nil && report["reasonUpdated"] == nil, "state must clear the old reason")

        report = try run("--tool", "")
        try check(
            report["tool"] == nil && report["toolUpdated"] == nil, "an empty value must clear the tool and its time"
        )

        _ = try run("--tool", "Bash")
        report = try run("--state", "done")
        try check(report["tool"] == nil && report["toolUpdated"] == nil, "done must clear the old tool")
        try check(
            report["name"] as? String == "Named" && report["goal"] as? String == "Ship"
                && report["parent"] as? String == "codex:" + other, "metadata must persist")
    }
}
