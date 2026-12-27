import Foundation

@MainActor
enum MonitorChecks {
    static func run() throws {
        precondition(OutputRate.formatted(3098) == 51.6.formatted(.number.precision(.fractionLength(1))))
        precondition(OutputRate.formatted(1) == 0.02.formatted(.number.precision(.fractionLength(2))))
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

        var titled = parent
        titled.threadTitle = "Original app thread"
        monitor.briefs[titled.uid] = Brief(
            name: "Luna headline", goal: "Finish", date: now, stamp: now,
            input: Luna.fingerprint(titled), activity: "Inspect results")
        precondition(monitor.name(titled) == "Original app thread" && monitor.caption(titled) == "Inspect results")
        titled.threadTitle = "Renamed in app"
        precondition(monitor.name(titled) == "Renamed in app")
        titled.parent = first.uid
        precondition(monitor.name(titled) == "Luna headline")
        titled.parent = nil
        monitor.rename(titled, to: "Manual")
        precondition(monitor.name(titled) == "Renamed in app")
        titled.threadTitle = nil
        precondition(monitor.name(titled) == "Manual")

        let ranges = [-87000 ... -85800, -86000 ... -85500, -30...20]
        let clipped = ActivityWindow.merge(
            ranges.map {
                DateInterval(
                    start: now.addingTimeInterval(Double($0.lowerBound)),
                    end: now.addingTimeInterval(Double($0.upperBound)))
            }, endingAt: now)
        precondition(clipped.map(\.duration) == [900, 30])
        var finished = parent
        finished.phase = .done
        finished.updated = now.addingTimeInterval(-599)
        finished.intervals = [DateInterval(start: now.addingTimeInterval(-7200), end: finished.updated)]
        let dashboard = Monitor(settings: settings)
        dashboard.apply(SessionSnapshot(date: now, rows: [finished], agyUnavailable: false))
        precondition(dashboard.rows.count == 1)
        let tick = now.addingTimeInterval(1)
        dashboard.apply(SessionSnapshot(date: tick, rows: [finished], agyUnavailable: false))
        precondition(dashboard.rows.isEmpty && dashboard.activity[.codex] == finished.intervals)
        dashboard.apply(SessionSnapshot(date: tick, rows: [finished, first], agyUnavailable: false))
        precondition(dashboard.contextRows == [finished] && dashboard.rows == [first])
        precondition(dashboard.running == 1 && dashboard.waiting == 0)
        for phase: Phase in [.running, .approval, .waiting, .failed, .idle, .unknown] {
            var old = finished
            old.phase = phase
            let snapshot = SessionSnapshot(date: tick, rows: [old], agyUnavailable: false)
            precondition(snapshot.visibleTasks.isEmpty == !(phase == .running || old.attention))
        }
        dashboard.apply(SessionSnapshot(date: tick, rows: [], agyUnavailable: false))
        precondition(dashboard.activity[.codex] == finished.intervals)
        dashboard.apply(SessionSnapshot(date: now.addingTimeInterval(86400), rows: [], agyUnavailable: false))
        precondition(dashboard.activity[.codex]?.isEmpty == true)
        let threadID = UUID().uuidString.lowercased()
        let env = Array("OTHER=x\0CODEX_THREAD_ID=\(threadID)\0".utf8)
        precondition(LiveCLI.codexID(env[...]) == threadID)
        precondition(LiveCLI.codexID(Array("XCODEX_THREAD_ID=\(threadID)\0".utf8)[...]) == nil)
        precondition(LiveCLI.codexID(Array("CODEX_THREAD_ID=invalid\0".utf8)[...]) == nil)
        let host = Session(id: threadID, provider: .codex, title: "Host", phase: .running, updated: now)
        var workers = (0..<10).map {
            Session(
                id: "worker-\($0)", provider: .claude, title: "Review", phase: .done, updated: now, pid: 123,
                codexLauncher: threadID)
        }
        let delegations = SessionSnapshot.reconcile(
            [host, parent, approval] + workers, at: now, links: [:], reports: absent)
        precondition(delegations.filter { $0.parent == host.uid && $0.nativeParent == nil }.count == 10)
        precondition(delegations.first { $0.uid == approval.uid }?.parent == nil)
        let recorder = Monitor(settings: settings)
        recorder.apply(SessionSnapshot(date: now, rows: delegations, agyUnavailable: false))
        let restartedMonitor = Monitor(settings: settings)
        precondition(LauncherCache(settings).links(at: now).count == 10)
        precondition(LauncherCache(settings).links(at: now)[workers[0].uid] == threadID)
        restartedMonitor.apply(SessionSnapshot(date: now.addingTimeInterval(20), rows: [], agyUnavailable: false))
        precondition(LauncherCache(settings).links(at: now.addingTimeInterval(20)).count == 10)
        precondition(LauncherCache(settings).links(at: now.addingTimeInterval(601)).isEmpty)
        workers[0].parent = parent.uid
        let native = SessionSnapshot.reconcile([host, parent] + workers, at: now, links: [:], reports: absent)
        precondition(native.first { $0.uid == workers[0].uid }?.parent == parent.uid)
        let cli = LiveCLI(
            pid: 99, started: now.addingTimeInterval(-30),
            model: "gemini-4-neon-xhigh", printing: true, conversation: UUID().uuidString)
        let live = LiveCLI.overlay([first], agy: [cli], now: now)
        let secondCLI = LiveCLI(
            pid: 100, started: now, model: cli.model, printing: true, conversation: UUID().uuidString)
        let pair = LiveCLI.overlay([], agy: [cli, secondCLI], now: now)
        precondition(pair.count == 2 && Set(pair.map(\.id)).count == 2)
        let neon = live.last!
        precondition(live.count == 2 && neon.displayModel == "Neon")
        precondition(neon.phase == .running && neon.pid == cli.pid && neon.indexPending)
        precondition(!Luna.wants(neon, prior: nil, launched: now, now: now))
        var printing = cli
        printing.request = "Compare the two forecasts"
        let pending = LiveCLI.overlay([], agy: [printing], now: now)[0]
        precondition(Luna.wants(pending, prior: nil, launched: now, includeAll: true, now: now))
        var history = child
        history.phase = .done
        history.updated = now.addingTimeInterval(-3600)
        history.goal = "Keep this goal"
        let batch = Luna.batch(
            [pending, history], briefs: [:], goals: [pending.uid: "Manual"],
            attempts: [:], retry: Luna.Retry(), launched: now, includeAll: true, now: now)
        precondition(batch == [pending, history])
        let preview = Brief(
            name: "予測比較", goal: "差が分かる", date: now, stamp: history.updated,
            input: Luna.fingerprint(history), activity: "二つの予測を照合する")
        monitor.briefs = Luna.usable([history.uid: preview], rows: batch, goals: [:], includeAll: true)
        precondition(monitor.caption(history) == preview.activity && monitor.goal(history) == history.goal)
        var indexed = neon
        indexed.indexPending = false
        indexed.phase = .waiting
        let merged = LiveCLI.overlay([indexed], agy: [cli], now: now)
        precondition(merged.count == 1 && merged.first?.phase == .waiting)
        precondition(LiveCLI.overlay([], agy: [], now: now).isEmpty)
        let terminal = LiveCLI(pid: 98, started: now, model: nil, printing: false, conversation: cli.conversation)
        precondition(LiveCLI.overlay([], agy: [terminal], now: now).isEmpty)
        precondition(Navigation(initialScope: .all).filtered(live).count == 2)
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
