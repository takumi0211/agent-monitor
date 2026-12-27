import Foundation
import SQLite3

// Fixture tests for state transitions. Reads nothing outside a temporary directory.
struct EventChecks {
    typealias Row = [String: Any]

    static let now = Date()
    static let root = FileManager.default.temporaryDirectory.appendingPathComponent(
        "EventChecks-" + UUID().uuidString)
    static var failures = 0

    static func expect<T: Equatable>(_ name: String, _ got: T?, _ want: T?) {
        let ok = got == want
        if !ok { failures += 1 }
        print(
            ok ? "  ok  " : "  FAIL", name,
            ok ? "" : "got \(String(describing: got)), want \(String(describing: want))")
    }

    static func near(_ range: DateInterval?, _ from: Double, _ to: Double) -> Bool {
        guard let range else { return false }
        return abs(now.timeIntervalSince(range.start) - from) < 0.1
            && abs(now.timeIntervalSince(range.end) - to) < 0.1
    }

    static func iso(_ ago: Double) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: now.addingTimeInterval(-ago))
    }

    static func write(_ rows: [Row], _ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encode(rows).write(to: url)
    }

    static func append(_ rows: [Row], _ url: URL) throws {
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: encode(rows))
    }

    static func encode(_ rows: [Row]) throws -> Data {
        var data = Data()
        for row in rows {
            data.append(try JSONSerialization.data(withJSONObject: row, options: .sortedKeys))
            data.append(10)
        }
        return data
    }

    // MARK: Claude Code

    static func user(_ ago: Double, _ text: String) -> Row {
        ["type": "user", "timestamp": iso(ago), "message": ["content": [["type": "text", "text": text]]]]
    }
    static func use(_ ago: Double, _ id: String, _ name: String = "Bash") -> Row {
        [
            "type": "assistant", "timestamp": iso(ago),
            "message": [
                "id": "m" + id, "stop_reason": "tool_use",
                "content": [["type": "tool_use", "id": id, "name": name]],
            ] as Row,
        ]
    }
    static func result(_ ago: Double, _ id: String) -> Row {
        [
            "type": "user", "timestamp": iso(ago),
            "message": ["content": [["type": "tool_result", "tool_use_id": id]]],
        ]
    }
    static func reply(_ ago: Double) -> Row {
        [
            "type": "assistant", "timestamp": iso(ago),
            "message": ["id": "end", "stop_reason": "end_turn", "content": [["type": "text", "text": "ok"]]] as Row,
        ]
    }

    // status nil means the parent process is gone. `began` is the age of the parent process.
    static func claude(
        status: String?, parent: [Row], child: [Row]? = nil, finished: Bool? = nil, began: Double = 3600
    ) throws -> (parent: Session?, child: Session?) {
        let base = root.appendingPathComponent(UUID().uuidString)
        let project = base.appendingPathComponent("projects/demo")
        try write(parent, project.appendingPathComponent("P.jsonl"))
        if let status {
            let stamp = now.timeIntervalSince1970 * 1000
            try write(
                [["sessionId": "P", "pid": Int(getpid()), "status": status, "statusUpdatedAt": stamp]],
                base.appendingPathComponent("sessions/P.json"))
        }
        if let child {
            let directory = project.appendingPathComponent("P/subagents")
            try write(child, directory.appendingPathComponent("agent-a.jsonl"))
            var meta: Row = ["description": "Child"]
            if let finished { meta["finished"] = finished }
            try write([meta], directory.appendingPathComponent("agent-a.meta.json"))
        }
        let rows = readClaude(now: now, base: base, processStart: now.addingTimeInterval(-began))
        return (rows.first { $0.id == "P" }, rows.first { $0.id == "P/agent-a" })
    }

    static func claudeChildren() throws {
        print("Claude children")
        let turn = [user(900, "Go"), reply(800)]
        for (status, phase) in [
            ("idle", Phase.done), ("waiting", .waiting), ("approval", .approval), ("busy", .running),
        ] as [(String, Phase)] {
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
        expect(
            "no open tool 120s", try child("idle", [user(800, "Work"), use(130, "t"), result(120, "t")]), .unknown)
        expect(
            "result after a long tool", try child("idle", [user(800, "Work"), use(500, "t"), result(5, "t")]),
            .running)
        expect("parent process gone", try child(nil, [user(800, "Work"), use(10, "t")]), .unknown)
        for flag in [nil, false, true] as [Bool?] {
            let name = flag.map { "\($0)" } ?? "missing"
            for ago in [5.0, 300] {
                expect(
                    "ended \(Int(ago))s, finished \(name)",
                    try child("busy", [user(800, "Work"), reply(ago)], flag), .done)
            }
        }
        expect("ended, parent gone", try child(nil, [user(800, "Work"), reply(300)]), .done)
        expect("resumed after end", try child("idle", [user(800, "Work"), reply(300), user(20, "More")]), .running)
        expect("finished without a reply", try child("busy", [user(800, "Work"), use(10, "t")], true), .idle)
        expect(
            "child interrupted",
            try child("busy", [user(800, "Work"), use(20, "t"), user(10, "[Request interrupted by user]")]), .idle)
    }

    static func claudeResumed() throws {
        print("Claude resumed process")
        let turn = [user(900, "Go"), reply(800)]
        func child(_ rows: [Row], began: Double) throws -> Session? {
            try claude(status: "busy", parent: turn, child: rows, began: began).child
        }
        let open = [user(800, "Work"), use(60, "t")]
        let stale = try child(open, began: 30)
        expect("open tool from the old process", stale?.phase, .unknown)
        expect("no tool", stale?.tool, nil)
        expect("no live interval", stale?.intervals.count, 0)
        expect("no open tool, old process", try child(open + [result(50, "t")], began: 30)?.phase, .unknown)
        expect("same process", try child(open, began: 70)?.phase, .running)
        expect(
            "child active after resume", try child(open + [user(20, "More"), use(10, "u")], began: 30)?.phase,
            .running)
        expect("ended before resume", try child([user(800, "Work"), reply(60)], began: 30)?.phase, .done)

        // A call the old process left open neither extends the grace period nor names the tool.
        let resumed = [user(800, "Work"), use(200, "t", "Old"), use(140, "u", "Young")]
        let orphan = try child(resumed + [result(130, "u")], began: 150)
        expect("orphan call ignored", orphan?.phase, .unknown)
        expect("  tool", orphan?.tool, nil)
        let open2 = try child(resumed, began: 150)
        expect("new call beside an orphan", open2?.phase, .running)
        expect("  tool", open2?.tool, "Young")

        let question = [user(800, "Go"), use(200, "q", "AskUserQuestion")]
        for (began, phase, tool) in [(3600, .waiting, "AskUserQuestion"), (150, .running, nil)]
            as [(Double, Phase, String?)]
        {
            let parent = try claude(status: "busy", parent: question, began: began).parent
            expect("parent question, process age \(Int(began))s", parent?.phase, phase)
            expect("  tool", parent?.tool, tool)
        }
    }

    static func claudeCache() throws {
        print("Claude child cache")
        let base = root.appendingPathComponent(UUID().uuidString)
        let project = base.appendingPathComponent("projects/demo")
        let log = project.appendingPathComponent("P/subagents/agent-a.jsonl")
        try write([user(900, "Go"), reply(800)], project.appendingPathComponent("P.jsonl"))
        try write(
            [["sessionId": "P", "pid": Int(getpid()), "status": "busy"]],
            base.appendingPathComponent("sessions/P.json"))
        try write([["description": "Child"]], project.appendingPathComponent("P/subagents/agent-a.meta.json"))
        let reader = ClaudeReader(root: base, processStart: now.addingTimeInterval(-3600))
        // Replace the content without changing size, date or inode: only a reparse can notice.
        func put(_ name: String, _ modified: Double) throws {
            let rows = [user(800, "Work"), use(10, "t", name)]
            if FileManager.default.fileExists(atPath: log.path) {
                let copy = log.appendingPathExtension("tmp")
                try write(rows, copy)
                let file = try FileHandle(forWritingTo: log)
                try file.write(contentsOf: Data(contentsOf: copy))
                try file.close()
                try FileManager.default.removeItem(at: copy)
            } else {
                try write(rows, log)
            }
            let date = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down) + modified)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: log.path)
        }
        func tool(_ later: Double) -> String? {
            reader.scan(now.addingTimeInterval(later)).first { $0.id == "P/agent-a" }?.tool
        }
        try put("Bash", -10)
        expect("first scan", tool(0), "Bash")
        try put("Grep", -10)
        expect("unchanged log survives a new listing", tool(16), "Bash")
        try put("Grep", -5)
        expect("changed log is reparsed", tool(32), "Grep")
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
        let late = try claude(
            status: nil, parent: [user(600, "Fix it"), reply(400), user(300, "[Request interrupted by user]")]
        ).parent
        expect("after the turn ended", late?.phase, .done)
        expect("interval not extended", near(late?.intervals.last, 600, 400), true)
        let quoted = try claude(
            status: nil, parent: [user(600, "[Request interrupted by user] means what?"), reply(400)]
        ).parent
        expect("quoted marker is a request", quoted?.request, "[Request interrupted by user] means what?")
    }

    // MARK: Codex

    static func event(_ ago: Double, _ kind: String, _ call: String? = nil, turn: String? = nil, extra: Row = [:])
        -> Row
    {
        var payload = extra
        payload["type"] = kind
        if let call { payload["call_id"] = call }
        if let turn { payload["turn_id"] = turn }
        return ["type": "event_msg", "timestamp": iso(ago), "payload": payload]
    }
    static func call(_ ago: Double, _ id: String, _ name: String = "shell") -> Row {
        [
            "type": "response_item", "timestamp": iso(ago),
            "payload": ["type": "function_call", "call_id": id, "name": name],
        ]
    }
    static func output(_ ago: Double, _ id: String) -> Row {
        [
            "type": "response_item", "timestamp": iso(ago),
            "payload": ["type": "function_call_output", "call_id": id],
        ]
    }

    // `quiet` is the age of the last write to both the log and the database, `created` that of the thread.
    static func codex(
        _ rows: [Row], quiet: Double = 1, created: Double = 1, agent: String = "''", source: String = "cli"
    ) throws -> Session? {
        let home = try codexHome(rows, quiet: quiet, created: created, agent: agent, source: source)
        return readCodex(now: now, base: home.base).first
    }

    static func codexHome(
        _ rows: [Row], quiet: Double = 1, created: Double = 1, agent: String = "''", source: String = "cli"
    ) throws -> (base: URL, log: URL) {
        let base = root.appendingPathComponent(UUID().uuidString)
        let file = base.appendingPathComponent("sessions/rollout.jsonl")
        try write(rows, file)
        let written = now.addingTimeInterval(-quiet)
        try FileManager.default.setAttributes([.modificationDate: written], ofItemAtPath: file.path)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let stamp = written.timeIntervalSince1970
        for sql in [
            "CREATE TABLE threads(id,rollout_path,name,title,cwd,updated_at,created_at,agent_path,source,archived)",
            "INSERT INTO threads VALUES('C','\(file.path)','','Demo','/tmp/demo',\(stamp),\(now.timeIntervalSince1970 - created),\(agent),'\(source)',0)",
        ] {
            if db == nil {
                precondition(sqlite3_open(base.appendingPathComponent("state_5.sqlite").path, &db) == SQLITE_OK)
            }
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
        return (base, file)
    }

    static func codexApprovals() throws {
        print("Codex approvals")
        let start = event(100, "task_started")
        let ask = event(80, "exec_approval_request")
        func phase(_ rows: [Row]) throws -> Phase? { try codex([start] + rows)?.phase }

        expect("anonymous", try phase([ask]), .approval)
        expect("unrelated end", try phase([ask, event(70, "exec_command_end", "x")]), .approval)
        expect(
            "unrelated begin and end",
            try phase([ask, event(70, "exec_command_begin", "x"), event(60, "exec_command_end", "x")]), .approval)
        expect("end without ID", try phase([ask, event(70, "exec_command_end")]), .approval)
        let running = [
            call(95, "x"), event(90, "exec_command_begin", "x"), ask, event(70, "exec_command_end", "x"),
            output(60, "x"),
        ]
        expect("already executing call ends", try phase(running), .approval)

        let parallel = [call(95, "a"), call(94, "b"), ask, output(70, "b")]
        expect("one of two candidates ends", try phase(parallel), .approval)
        expect("both candidates end", try phase(parallel + [output(60, "a")]), .running)
        expect(
            "only candidate begins", try phase([call(95, "a"), ask, event(70, "exec_command_begin", "a")]), .running
        )
        expect(
            "two requests, one call left", try phase([call(95, "a"), ask, call(78, "b"), ask, output(70, "a")]),
            .approval)
        expect("anonymous input", try phase([event(80, "request_user_input"), output(70, "x")]), .waiting)

        let known = [call(95, "a"), event(80, "exec_approval_request", "a"), event(70, "exec_command_end", "b")]
        expect("known ID, other ends", try phase(known), .approval)
        expect("known ID begins", try phase(known + [event(60, "exec_command_begin", "a")]), .running)
        expect("known resolved, anonymous left", try phase([ask] + known + [output(60, "a")]), .approval)

        for (kind, want) in [("task_complete", Phase.done), ("turn_aborted", .idle), ("task_failed", .failed)]
            as [(String, Phase)]
        {
            expect(kind, try phase([ask, event(60, kind)]), want)
        }
        expect("next turn", try phase([ask, event(60, "task_complete"), event(50, "task_started")]), .running)
    }

    static func codexPendingTool() throws {
        print("Codex pending tool")
        let start = event(100, "task_started")
        func check(_ name: String, _ rows: [Row], _ phase: Phase, _ tool: String?) throws {
            let row = try codex([start] + rows)
            expect(name, row?.phase, phase)
            expect("  tool", row?.tool, tool)
        }
        // "alpha" sorts first, so picking any open call would name the wrong tool.
        let calls = [call(95, "a", "alpha"), call(94, "b", "beta")]
        let ask = event(80, "exec_approval_request")
        let askB = event(80, "exec_approval_request", "b")
        try check("known ID, parallel call", calls + [askB], .approval, "beta")
        try check("known ID, other call ends", calls + [askB, output(70, "a")], .approval, "beta")
        try check("known ID resolved", calls + [askB, output(70, "b")], .running, "alpha")
        try check("known ID without a call", calls + [event(80, "exec_approval_request", "z")], .approval, nil)
        try check("two approvals", calls + [askB, event(79, "exec_approval_request", "a")], .approval, nil)
        try check(
            "approval outranks input", calls + [event(81, "request_user_input", "a"), askB], .approval, "beta")
        try check("input call", calls + [call(80, "c", "request_user_input")], .waiting, "request_user_input")
        try check("anonymous, two candidates", calls + [ask], .approval, nil)
        try check("anonymous, one candidate left", calls + [ask, output(70, "a")], .approval, "beta")
        try check(
            "anonymous, other call executing", calls + [event(90, "exec_command_begin", "a"), ask], .approval,
            "beta")
        try check("anonymous, no candidate", [ask, call(70, "a", "alpha")], .approval, nil)
        try check("anonymous, same tool twice", [call(95, "a"), call(94, "b"), ask], .approval, "shell")
        try check("no request", calls, .running, "alpha")
        try check(
            "input call cannot own approval",
            [call(95, "a", "alpha"), call(90, "c", "request_user_input"), ask, output(70, "a")],
            .waiting, "request_user_input")

        // A run that failed in the sandbox can ask again under the same call.
        let retried = [
            call(95, "a", "alpha"), event(90, "exec_command_begin", "a"), event(85, "exec_command_end", "a"), ask,
        ]
        try check("retry after a failed run", retried, .approval, "alpha")
        try check("retry begins", retried + [event(70, "exec_command_begin", "a")], .running, "alpha")
        try check("retry beside a parallel call", retried + [call(75, "b", "beta")], .approval, "alpha")
    }

    static func codexTurns() throws {
        print("Codex turn IDs")
        let turns = [
            event(100, "task_started", turn: "old"), event(90, "task_started", turn: "new"), call(85, "a", "alpha"),
        ]
        func phase(_ rows: [Row]) throws -> Phase? { try codex(turns + rows)?.phase }
        for kind in ["exec_approval_request", "request_user_input", "task_complete"] {
            expect("late \(kind)", try phase([event(80, kind, turn: "old")]), .running)
        }
        for turn in ["new", "", nil] as [String?] {
            let ask = event(80, "exec_approval_request", "a", turn: turn)
            expect("approval, turn \(turn ?? "missing")", try phase([ask]), .approval)
            expect("  resolved", try phase([ask, event(70, "exec_command_begin", "a", turn: turn)]), .running)
        }
        expect("current turn ends", try phase([event(80, "task_complete", turn: "new")]), .done)
    }

    // Only the last 12 MB are read at first, so the start event must be recovered from before that.
    static func codexTail() throws {
        print("Codex long log")
        let filler: Row = ["type": "filler", "text": String(repeating: "x", count: 100_000)]
        for turn in ["mine", ""] {
            let rows =
                [event(100, "task_started", turn: turn)] + Array(repeating: filler, count: 130) + [
                    call(50, "a", "alpha")
                ]
            let home = try codexHome(rows)
            let reader = CodexReader(root: home.base)
            func scan() -> Session? { reader.scan(now: now).first }

            let first = scan()
            expect("turn '\(turn)' running", first?.phase, .running)
            expect("  tool", first?.tool, "alpha")
            expect("  start recovered", near(first?.intervals.last, 100, 0), true)
            if !turn.isEmpty {
                try append([event(40, "task_complete", turn: "older")], home.log)
                expect("  late completion", scan()?.phase, .running)
            }
            try append([event(30, "task_complete", turn: turn.isEmpty ? "new" : turn)], home.log)
            expect("  completed", scan()?.phase, .done)
        }
    }

    static func codexSpawned() throws {
        func message(_ author: String, _ recipient: String, _ text: String) -> Row {
            [
                "type": "response_item", "timestamp": iso(20),
                "payload": [
                    "type": "agent_message", "author": author, "recipient": recipient,
                    "content": [["type": "input_text", "text": text]],
                ] as Row,
            ]
        }
        let addressed = try codex(
            [
                event(30, "task_started"), message("/root", "/root/a", "Check tests"),
                message("/root/a", "/root", "Report"), message("/root", "/root/b", "Other assignment"),
            ],
            created: 100, agent: "'/root/a'")
        expect("only the direct parent assignment", addressed?.request, "Check tests")
        let user: Row = [
            "type": "response_item", "timestamp": iso(20),
            "payload": [
                "type": "message", "role": "user", "content": [["type": "input_text", "text": "Find bug"]],
            ] as Row,
        ]
        expect("user input item", try codex([event(30, "task_started"), user])?.request, "Find bug")
        print("Codex spawned thread without agent path")
        let source = #"{"subagent":{"thread_spawn":{"parent_thread_id":"PARENT"}}}"#
        let old: Row = ["started_at": now.timeIntervalSince1970 - 500]
        let usage: Row = ["info": ["last_token_usage": ["output_tokens": 50]] as Row]
        // The parent's history is replayed with new envelope timestamps.
        let replay = [
            event(99, "task_started", extra: old), call(99, "p"),
            event(99, "exec_approval_request", "p"), event(50, "token_count", extra: usage),
        ]
        for agent in ["NULL", "''"] {
            let row = try codex(replay, created: 100, agent: agent, source: source)
            expect("parent", row?.parent, Provider.codex.rawValue + "PARENT")
            expect("replayed approval ignored", row?.phase, .unknown)
            expect("replayed usage ignored", row?.tokens, nil)
            let own = try codex(replay + [event(40, "task_started")], created: 100, agent: agent, source: source)
            expect("own turn", own?.phase, .running)
            expect("note", own?.note, "Subagent")
        }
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
        expect(
            "no open call 9 min", try codex([start, call(550, "a"), output(540, "a")], quiet: 540)?.phase, .running)
        expect("open call 59 min", try codex([start, call(3540, "a")], quiet: 3540)?.phase, .running)
        expect("open call 61 min", try codex([start, call(3660, "a")], quiet: 3660)?.phase, .unknown)
    }

    static func manyThreads() throws {
        let (base, _) = try codexHome([event(20, "task_started")])
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let path = base.appendingPathComponent("state_5.sqlite").path
        precondition(sqlite3_open(path, &db) == SQLITE_OK)
        precondition(
            sqlite3_exec(db, "ALTER TABLE threads ADD COLUMN model TEXT DEFAULT 'gpt-test'", nil, nil, nil)
                == SQLITE_OK)
        for i in 0..<69 {
            let sql = """
                INSERT INTO threads SELECT 'extra-\(i)',rollout_path,name,title,cwd,updated_at,
                    created_at,agent_path,source,archived,model FROM threads WHERE id='C'
                """
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        }
        let rows = readCodex(now: now, base: base)
        expect("70 recent sessions survive the old 64-thread boundary", rows.count, 70)
        expect("every model read", rows.filter { $0.model == "gpt-test" }.count, 70)
    }

    static func tokenBreakdown() throws {
        let counts = ["input_tokens": 1000, "cached_input_tokens": 800, "output_tokens": 55]
        let info: Row = ["last_token_usage": counts, "total_token_usage": counts]
        let usage = event(120, "token_count", extra: ["info": info])
        let task = try codex([event(180, "task_started"), usage, usage, event(90, "task_complete")])
        expect("Codex totals outlive rate", task?.totals, TokenTotals(input: 200, cached: 800, output: 55))
        expect("Codex rate decays", task?.tokens, 0)
        var message = reply(100)
        var payload = message["message"] as! Row
        payload["usage"] = [
            "input_tokens": 3, "cache_creation_input_tokens": 25, "cache_read_input_tokens": 500,
            "output_tokens": 99,
        ]
        message["message"] = payload
        let session = try claude(status: nil, parent: [user(150, "Test"), message, message]).parent
        expect("Claude nonoverlapping counts", session?.totals, TokenTotals(input: 28, cached: 500, output: 99))
        let partial = TokenTotals.sum([session?.totals ?? TokenTotals(), TokenTotals(output: 4)])
        expect("Partial cache counts", partial, TokenTotals(input: 28, cached: 500, output: 103, partial: true))
    }

    static func run() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try tokenBreakdown()
        try claudeChildren()
        try claudeResumed()
        try claudeCache()
        try claudeInterruptions()
        try codexApprovals()
        try codexPendingTool()
        try codexTurns()
        try codexTail()
        try codexSpawned()
        try codexQuiet()
        try manyThreads()
        print(failures == 0 ? "PASS" : "FAILED \(failures) checks")
        if failures > 0 {
            try? FileManager.default.removeItem(at: root)
            exit(1)
        }
    }
}
