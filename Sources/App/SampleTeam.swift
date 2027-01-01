import Foundation

// --capture uses only synthetic tasks, never the local providers.
func sampleTeam() -> [Session] {
    let now = Date()
    if CommandLine.arguments.contains("--wide-team") {
        return (0..<45).map { i in
            Session(id: "demo-\(i)", provider: .claude, title: i == 0 ? "Team" : "Worker \(i)",
                    phase: .running, started: now.addingTimeInterval(-120), updated: now,
                    parent: i == 0 ? nil : Provider.claude.rawValue + "demo-0")
        }
    }
    let team: [(Provider, String, Phase, String, String)] = [
        (.claude, "Release preparation", .running, "Prepare the next release", "Agent"),
        (.codex, "Database migration", .approval, "Apply the reviewed schema", "Shell"),
        (.claude, "Search index", .running, "Index the sample library", "Edit"),
        (.agy, "Keyboard navigation", .running, "Reach every control by keyboard", "Read"),
        (.codex, "Quality assurance", .running, "Verify offline workflows", "Shell"),
        (.claude, "Release notes", .running, "Summarize changes since v1.2", "Write"),
        (.agy, "Design review", .done, "Check contrast in both themes", ""),
        (.codex, "API reference", .done, "Document the new endpoints", ""),
    ]
    return team.enumerated().map { i, item in
        let start = now.addingTimeInterval(Double(i * 180 - 2600))
        let end = item.2 == .done ? now.addingTimeInterval(-120) : now
        return Session(
            id: "sample-\(i)", provider: item.0, title: item.1, phase: item.2,
            started: start, updated: end, tokens: item.2 == .running ? 460 + i * 57 : nil,
            totals: TokenTotals(input: 1500 + i * 120, cached: 12000 + i * 2500, output: 2100 + i * 130),
            intervals: [DateInterval(start: start, end: end)],
            parent: [nil, 0, 0, 2, nil, 4, 4, 0][i].map { team[$0].0.rawValue + "sample-" + String($0) },
            tool: item.4, goal: item.3)
    }
}
