import Foundation

@MainActor
enum MonitorChecks {
    static func run() throws {
        let suite = "AgentTests-" + UUID().uuidString
        let settings = UserDefaults(suiteName: suite)!
        defer { settings.removePersistentDomain(forName: suite) }
        let monitor = Monitor(settings: settings)
        precondition(!monitor.enabled && monitor.briefs.isEmpty)
        let now = Date()
        var parent = Session(id: "root", provider: .codex, title: "Root", phase: .running, updated: now, cli: true)
        let first = Session(
            id: "a", provider: .codex, title: "A", phase: .running, updated: now, parent: parent.uid)
        let second = Session(
            id: "b", provider: .codex, title: "B", phase: .running, updated: now, parent: first.uid)
        var approval = Session(id: "c", provider: .claude, title: "C", phase: .approval, updated: now)
        var stale = first
        stale.phase = .waiting
        stale.updated = now.addingTimeInterval(-90)
        let rows = [parent, second, first, stale, approval]
        let absent = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        func snapshot(_ sessions: [Session]) -> [Session] {
            SessionSnapshot.reconcile(sessions, at: now, links: [approval.uid: parent.uid], reports: absent)
        }
        monitor.rows = snapshot(rows)
        precondition(monitor.rows == snapshot(rows.reversed()))
        precondition(monitor.rows.map(\.id) == ["c", "a", "b", "root"])
        precondition(monitor.waiting == 1 && monitor.running == 3)
        let child = monitor.rows[2]
        precondition(child.focusTarget(in: monitor.rows).uid == parent.uid)
        parent.cli = false
        precondition(child.focusTarget(in: snapshot([first, second, parent])).uid == child.uid)
        let linked = monitor.rows[0]
        precondition(linked.parent == parent.uid && linked.focusTarget(in: monitor.rows).uid == linked.uid)

        approval.goal = "First"
        monitor.rename(approval, to: "Custom")
        approval.goal = "Updated"
        precondition(monitor.goal(approval) == "Updated")
        monitor.setGoal(approval, "Manual")
        let restored = Monitor(settings: settings)
        precondition(restored.name(approval) == "Custom" && restored.goal(approval) == "Manual")
        restored.setGoal(approval, "")
        precondition(restored.goal(approval) == "Updated")

        let ranges = [-4500 ... -3000, -3300 ... -2700, -30...20]
        let clipped = ActivityWindow.merge(
            ranges.map {
                DateInterval(
                    start: now.addingTimeInterval(Double($0.lowerBound)),
                    end: now.addingTimeInterval(Double($0.upperBound)))
            }, endingAt: now)
        precondition(clipped.map(\.duration) == [900, 30])
        try ownerLookup()
        print("Monitor / persistence / routing / activity OK")
    }

    private static func ownerLookup() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
        child.arguments = ["-f", file.path]
        child.standardOutput = FileHandle.nullDevice
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        func pid() -> Int32? { RolloutOwner.find(path: file.path, processName: "tail") }
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline && pid() == nil { Thread.sleep(forTimeInterval: 0.05) }
        precondition(pid() == child.processIdentifier)
        precondition(RolloutOwner.find(path: file.path) == nil)
        child.terminate()
        child.waitUntilExit()
        precondition(pid() == nil)
    }
}
