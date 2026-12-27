import Foundation
import SQLite3

// Fixture tests for state transitions. Reads nothing outside a temporary directory.
// swiftc -parse-as-library Core.swift Claude.swift Codex.swift Tests/EventChecks.swift -o build/event-check
@main struct EventChecks {
    typealias Row = [String: Any]

    static let now = Date()
    static let root = FileManager.default.temporaryDirectory.appendingPathComponent("EventChecks-" + UUID().uuidString)
    static var failures = 0

    static func expect<T: Equatable>(_ name: String, _ got: T?, _ want: T?) {
        let ok = got == want
        if !ok { failures += 1 }
        print(ok ? "  ok  " : "  FAIL", name, ok ? "" : "got \(String(describing: got)), want \(String(describing: want))")
    }

    static func near(_ range: DateInterval?, _ from: Double, _ to: Double) -> Bool {
        guard let range else { return false }
        return abs(now.timeIntervalSince(range.start) - from) < 0.1 && abs(now.timeIntervalSince(range.end) - to) < 0.1
    }

    static func iso(_ ago: Double) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: now.addingTimeInterval(-ago))
    }

    static func write(_ rows: [Row], _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data()
        for row in rows {
            data.append(try JSONSerialization.data(withJSONObject: row, options: .sortedKeys))
            data.append(10)
        }
        try data.write(to: url)
    }

    // MARK: Claude Code

    static func user(_ ago: Double, _ text: String) -> Row {
        ["type": "user", "timestamp": iso(ago), "message": ["content": [["type": "text", "text": text]]]]
    }
    static func use(_ ago: Double, _ id: String, _ name: String = "Bash") -> Row {
        ["type": "assistant", "timestamp": iso(ago),
         "message": ["id": "m" + id, "stop_reason": "tool_use",
                     "content": [["type": "tool_use", "id": id, "name": name]]] as Row]
    }
    static func result(_ ago: Double, _ id: String) -> Row {
        ["type": "user", "timestamp": iso(ago), "message": ["content": [["type": "tool_result", "tool_use_id": id]]]]
    }
    static func reply(_ ago: Double) -> Row {
        ["type": "assistant", "timestamp": iso(ago),
         "message": ["id": "end", "stop_reason": "end_turn", "content": [["type": "text", "text": "ok"]]] as Row]
    }

    // status nil means the parent process is gone.
    static func claude(status: String?, parent: [Row], child: [Row]? = nil, finished: Bool? = nil) throws -> (parent: Session?, child: Session?) {
        let base = root.appendingPathComponent(UUID().uuidString)
        let project = base.appendingPathComponent("projects/demo")
        try write(parent, project.appendingPathComponent("P.jsonl"))
        if let status {
            let stamp = now.timeIntervalSince1970 * 1000
            try write([["sessionId": "P", "pid": Int(getpid()), "status": status, "statusUpdatedAt": stamp]],
                      base.appendingPathComponent("sessions/P.json"))
        }
        if let child {
            let directory = project.appendingPathComponent("P/subagents")
            try write(child, directory.appendingPathComponent("agent-a.jsonl"))
            var meta: Row = ["description": "Child"]
            if let finished { meta["finished"] = finished }
            try write([meta], directory.appendingPathComponent("agent-a.meta.json"))
        }
        let rows = readClaude(now: now, base: base)
        return (rows.first { $0.id == "P" }, rows.first { $0.id == "P/agent-a" })
    }

    static func claudeChildren() throws {
        print("Claude children")
        let turn = [user(900, "Go"), reply(800)]
        for (status, phase) in [("idle", Phase.done), ("waiting", .waiting), ("approval", .approval), ("busy", .running)] as [(String, Phase)] {
            for ago in [10.0, 120, 590] {
                let pair = try claude(status: status, parent: turn, child: [user(800, "Work"), use(ago, "t")])
                expect("parent \(status)", pair.parent?.phase, phase)
                expect("parent \(status), open tool \(Int(ago))s", pair.child?.phase, .running)
                expect("  tool", pair.child?.tool, "Bash")
                expect("  live interval", near(pair.child?.intervals.last, 800, 0), true)
            }
        }
        func child(_ status: String?, _ rows: [Row], _ finished: Bool? = nil) throws -> Phase? {
            try claude(status: status, parent: turn, child: rows, finished: finished).child?.phase
        }
        expect("open tool 610s", try child("idle", [user(800, "Work"), use(610, "t")]), .unknown)
        expect("no open tool 60s", try child("idle", [user(800, "Work"), use(70, "t"), result(60, "t")]), .running)
        expect("no open tool 120s", try child("idle", [user(800, "Work"), use(130, "t"), result(120, "t")]), .unknown)
        expect("result after a long tool", try child("idle", [user(800, "Work"), use(500, "t"), result(5, "t")]), .running)
        expect("parent process gone", try child(nil, [user(800, "Work"), use(10, "t")]), .unknown)
        for flag in [nil, false, true] as [Bool?] {
            let name = flag.map { "\($0)" } ?? "missing"
            for ago in [5.0, 300] {
                expect("ended \(Int(ago))s, finished \(name)", try child("busy", [user(800, "Work"), reply(ago)], flag), .done)
            }
        }
        expect("ended, parent gone", try child(nil, [user(800, "Work"), reply(300)]), .done)
        expect("resumed after end", try child("idle", [user(800, "Work"), reply(300), user(20, "More")]), .running)
        expect("finished without a reply", try child("busy", [user(800, "Work"), use(10, "t")], true), .idle)
        expect("child interrupted", try child("busy", [user(800, "Work"), use(20, "t"), user(10, "[Request interrupted by user]")]), .idle)
    }

    static func claudeInterruptions() throws {
        print("Claude interruptions")
        for text in ["[Request interrupted by user]", "[Request interrupted by user for tool use]"] {
            let turn = [user(600, "Fix it"), use(500, "t"), user(300, text)]
            for status in [nil, "idle"] as [String?] {
                let row = try claude(status: status, parent: turn).parent
                expect("phase", row?.phase, .idle)
                expect("request kept", row?.request, "Fix it")
                expect("one interval", row?.intervals.count, 1)
                expect("interval saved", near(row?.intervals.first, 600, 300), true)
                expect("no tool", row?.tool, nil)
                expect("recent tools kept", row?.recentTools, ["Bash"])
            }
            let next = try claude(status: nil, parent: turn + [user(200, "Again"), reply(100)]).parent
            expect("next turn done", next?.phase, .done)
            expect("next request", next?.request, "Again")
            expect("two intervals", next?.intervals.count, 2)
            expect("second interval", near(next?.intervals.last, 200, 100), true)
        }
        let late = try claude(status: nil, parent: [user(600, "Fix it"), reply(400), user(300, "[Request interrupted by user]")]).parent
        expect("after the turn ended", late?.phase, .done)
        expect("interval not extended", near(late?.intervals.last, 600, 400), true)
        let quoted = try claude(status: nil, parent: [user(600, "[Request interrupted by user] means what?"), reply(400)]).parent
        expect("quoted marker is a request", quoted?.request, "[Request interrupted by user] means what?")
    }

    // MARK: Codex

    static func event(_ ago: Double, _ kind: String, _ call: String? = nil) -> Row {
        var payload: Row = ["type": kind]
        if let call { payload["call_id"] = call }
        return ["type": "event_msg", "timestamp": iso(ago), "payload": payload]
    }
    static func call(_ ago: Double, _ id: String, _ name: String = "shell") -> Row {
        ["type": "response_item", "timestamp": iso(ago), "payload": ["type": "function_call", "call_id": id, "name": name]]
    }
    static func output(_ ago: Double, _ id: String) -> Row {
        ["type": "response_item", "timestamp": iso(ago), "payload": ["type": "function_call_output", "call_id": id]]
    }

    // `quiet` is the age of the last write to both the log and the database.
    static func codex(_ rows: [Row], quiet: Double = 1) throws -> Session? {
        let base = root.appendingPathComponent(UUID().uuidString)
        let file = base.appendingPathComponent("sessions/rollout.jsonl")
        try write(rows, file)
        let written = now.addingTimeInterval(-quiet)
        try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: file.path)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let stamp = written.timeIntervalSince1970
        for sql in ["CREATE TABLE threads(id,rollout_path,name,title,cwd,updated_at,created_at,agent_path,source,archived)",
                    "INSERT INTO threads VALUES('C','\(file.path)','','Demo','/tmp/demo',\(stamp),\(stamp),'','cli',0)"] {
            if db == nil { precondition(sqlite3_open(base.appendingPathComponent("state_5.sqlite").path, &db) == SQLITE_OK) }
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
        return readCodex(now: now, base: base).first
    }

    static func codexApprovals() throws {
        print("Codex approvals")
        let start = event(100, "task_started")
        let ask = event(80, "exec_approval_request")
        func phase(_ rows: [Row]) throws -> Phase? { try codex([start] + rows)?.phase }

        expect("anonymous", try phase([ask]), .approval)
        expect("unrelated end", try phase([ask, event(70, "exec_command_end", "x")]), .approval)
        expect("unrelated begin and end", try phase([ask, event(70, "exec_command_begin", "x"), event(60, "exec_command_end", "x")]), .approval)
        expect("end without ID", try phase([ask, event(70, "exec_command_end")]), .approval)
        let running = [call(95, "x"), event(90, "exec_command_begin", "x"), ask, event(70, "exec_command_end", "x"), output(60, "x")]
        expect("already executing call ends", try phase(running), .approval)

        let parallel = [call(95, "a"), call(94, "b"), ask, output(70, "b")]
        expect("one of two candidates ends", try phase(parallel), .approval)
        expect("both candidates end", try phase(parallel + [output(60, "a")]), .running)
        expect("only candidate begins", try phase([call(95, "a"), ask, event(70, "exec_command_begin", "a")]), .running)
        expect("two requests, one call left", try phase([call(95, "a"), ask, call(78, "b"), ask, output(70, "a")]), .approval)
        expect("anonymous input", try phase([event(80, "request_user_input"), output(70, "x")]), .waiting)

        let known = [call(95, "a"), event(80, "exec_approval_request", "a"), event(70, "exec_command_end", "b")]
        expect("known ID, other ends", try phase(known), .approval)
        expect("known ID begins", try phase(known + [event(60, "exec_command_begin", "a")]), .running)
        expect("known resolved, anonymous left", try phase([ask] + known + [output(60, "a")]), .approval)

        for (kind, want) in [("task_complete", Phase.done), ("turn_aborted", .idle), ("task_failed", .failed)] as [(String, Phase)] {
            expect(kind, try phase([ask, event(60, kind)]), want)
        }
        expect("next turn", try phase([ask, event(60, "task_complete"), event(50, "task_started")]), .running)
    }

    static func codexQuiet() throws {
        print("Codex long calls")
        let start = event(4000, "task_started")
        let long = try codex([start, call(660, "a", "wait")], quiet: 660)
        expect("open call 11 min", long?.phase, .running)
        expect("tool", long?.tool, "wait")
        expect("live interval", near(long?.intervals.last, 4000, 0), true)
        let none = try codex([start, call(670, "a"), output(660, "a")], quiet: 660)
        expect("no open call 11 min", none?.phase, .unknown)
        expect("no live interval", none?.intervals.count, 0)
        expect("no open call 9 min", try codex([start, call(550, "a"), output(540, "a")], quiet: 540)?.phase, .running)
        expect("open call 59 min", try codex([start, call(3540, "a")], quiet: 3540)?.phase, .running)
        expect("open call 61 min", try codex([start, call(3660, "a")], quiet: 3660)?.phase, .unknown)
    }

    static func main() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try claudeChildren()
        try claudeInterruptions()
        try codexApprovals()
        try codexQuiet()
        print(failures == 0 ? "PASS" : "FAILED \(failures) checks")
        if failures > 0 {
            try? FileManager.default.removeItem(at: root)
            exit(1)
        }
    }
}
