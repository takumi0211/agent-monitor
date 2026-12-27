import Foundation
import SQLite3

private typealias Event = [String: Any]

private let activePhases: Set<Phase> = [.running, .approval, .waiting]
private let activityKinds: Set<String> = [
    "function_call", "function_call_output", "custom_tool_call", "custom_tool_call_output",
    "agent_message", "agent_reasoning", "exec_command_begin", "exec_command_end",
    "patch_apply_begin", "patch_apply_end",
]

// Older logs write an empty ID when the turn is unknown.
private func knownTurn(_ payload: Event) -> String? {
    guard let id = payload["turn_id"] as? String, !id.isEmpty else { return nil }
    return id
}

private struct Rollout {
    var offset: UInt64 = 0
    var inode: UInt64 = 0
    var phase = Phase.unknown
    var requestText = ""
    var recentTools: [String] = []
    var calls = [String: String]()
    var start: Date?
    var updated = Date.distantPast
    var touched = Date.distantPast
    var ranges: [DateInterval] = []
    var counts: [(Date, Int)] = []
    var hasUsage = false
    var cumulative: TokenTotals?
    var recorded = TokenTotals()
    var turn: String?
    var pending: [String: Phase] = [:]
    // Requests logged without an ID, each with the open calls it may belong to.
    // An empty set means no known call matches, so only the end of the turn releases it.
    var anonymous: [(phase: Phase, calls: Set<String>)] = []
    // Calls seen to begin executing and not yet finished.
    var executing = Set<String>()
    // True when only the end of the log was read.
    var tail = false
    // Where the tail began, until the missing start event has been searched for.
    var edge: UInt64?

    // The tool to show for the current phase. While a request is open, only the calls it may
    // belong to count, and the name is nil unless all of them agree on it.
    var tool: String? {
        guard phase == .approval || phase == .waiting else {
            return phase == .running ? calls.values.sorted().first : nil
        }
        var names = Set<String>()
        for (call, kind) in pending where kind == phase {
            guard let name = calls[call] else { return nil }
            names.insert(name)
        }
        for item in anonymous where item.phase == phase {
            if item.calls.isEmpty { return nil }
            for call in item.calls {
                guard let name = calls[call] else { return nil }
                names.insert(name)
            }
        }
        return names.count == 1 ? names.first : nil
    }

    private mutating func settle() {
        let open = Array(pending.values) + anonymous.map { $0.phase }
        if open.isEmpty { phase = .running } else { phase = open.contains(.approval) ? .approval : .waiting }
    }

    private mutating func ask(_ next: Phase, call: String?) {
        if let call {
            pending[call] = next
        } else {
            // A call already waiting for something else cannot own this request. One that ran but has
            // no output yet still can, because a run that fails in the sandbox may ask to retry.
            let open = calls.keys.filter { !executing.contains($0) && (pending[$0] ?? next) == next }
            anonymous.append((phase: next, calls: Set(open)))
        }
        settle()
    }

    // A call that begins or ends is past its approval. An anonymous request is over
    // once that holds for every call it may belong to; unrelated progress proves nothing.
    private mutating func release(_ call: String) {
        pending[call] = nil
        var kept: [(phase: Phase, calls: Set<String>)] = []
        for var item in anonymous {
            let matched = item.calls.remove(call) != nil
            if !matched || !item.calls.isEmpty { kept.append(item) }
        }
        anonymous = kept
    }

    mutating func ingest(_ line: Data, agent: String, since: Date, clock: ISO8601DateFormatter) {
        // Keep only a bounded excerpt of a user request or a directly addressed assignment.
        let prefix = String(decoding: line.prefix(280), as: UTF8.self)
        guard
            prefix.contains("event_msg") || prefix.contains("function_call")
                || prefix.contains("custom_tool_call") || prefix.contains("agent_message")
                || prefix.contains(#""role":"user""#) || prefix.contains(#""role": "user""#)
        else { return }
        guard let row = try? JSONSerialization.jsonObject(with: line) as? Event,
            let outer = row["type"] as? String, outer == "event_msg" || outer == "response_item",
            let payload = row["payload"] as? Event, let kind = payload["type"] as? String,
            let iso = row["timestamp"] as? String, let stamp = clock.date(from: iso),
            stamp >= since
        else { return }
        let begun: Date? = (payload["started_at"] as? Double).map(Date.init(timeIntervalSince1970:))
        let ended: Date? = (payload["completed_at"] as? Double).map(Date.init(timeIntervalSince1970:))
        // Forked histories replay the parent's events with new envelope timestamps.
        if let begun, begun < since { return }
        if let ended, ended < since { return }
        if outer == "response_item", kind == "message" || kind == "agent_message" {
            guard phase != .unknown, turn == nil || knownTurn(payload) == nil || turn == knownTurn(payload) else {
                return
            }
            if kind == "agent_message" {
                guard !agent.isEmpty, payload["recipient"] as? String == agent,
                    payload["author"] as? String == (agent as NSString).deletingLastPathComponent
                else { return }
            } else {
                guard payload["role"] as? String == "user", since == .distantPast else { return }
            }
            for item in payload["content"] as? [Event] ?? [] where item["type"] as? String == "input_text" {
                guard let text = item["text"] as? String, !text.isEmpty,
                    !text.hasPrefix("# AGENTS.md"), !text.hasPrefix("<environment_context>"),
                    !text.hasPrefix("<turn_aborted>"), !text.hasPrefix("<subagent_notification>")
                else { continue }
                requestText = String(text.prefix(400))
            }
            return
        }
        updated = max(updated, stamp)

        // The start event lies before the tail, so activity itself proves the turn is running.
        if tail, phase == .unknown, activityKinds.contains(kind) { phase = .running }
        // Until a subagent starts its own turn, requests and usage belong to the replayed parent.
        let live = since == .distantPast || tail || phase != .unknown
        let call = payload["call_id"] as? String
        let turnID = knownTurn(payload)
        // A late event of an older turn must not end the current one or open a request in it.
        if kind != "task_started", kind != "turn_started", let turn, let turnID, turn != turnID { return }

        if live, let call {
            if kind == "function_call" || kind == "custom_tool_call", let name = payload["name"] as? String {
                let label = String(name.prefix(48))
                calls[call] = label
                recentTools = Array((recentTools + [label]).suffix(6))
            } else if kind.hasSuffix("_output") {
                calls[call] = nil
            }
        }
        switch kind {
        case "user_message":
            if live, let text = payload["message"] as? String, !text.hasPrefix("# AGENTS.md") {
                requestText = String(text.prefix(400))
            }
        case "task_started", "turn_started":
            calls.removeAll()
            recentTools.removeAll()
            requestText = ""
            start = begun ?? stamp
            turn = turnID
            phase = .running
            pending.removeAll()
            anonymous.removeAll()
            executing.removeAll()
        case "task_complete", "turn_complete", "turn_aborted", "task_failed":
            start = begun ?? start
            if let start, stamp > start { ranges.append(DateInterval(start: start, end: stamp)) }
            if kind == "turn_aborted" {
                phase = .idle
            } else if kind == "task_failed" {
                phase = .failed
            } else {
                phase = .done
            }
            pending.removeAll()
            anonymous.removeAll()
            executing.removeAll()
        case "exec_approval_request", "apply_patch_approval_request", "request_permissions":
            if live { ask(.approval, call: call) }
        case "request_user_input":
            if live { ask(.waiting, call: call) }
        case "function_call":
            guard live, let name = payload["name"] as? String else { return }
            if name == "request_permissions" {
                ask(.approval, call: call)
            } else if name == "request_user_input" {
                ask(.waiting, call: call)
            }
        case "function_call_output", "custom_tool_call_output", "exec_command_begin",
            "exec_command_end", "patch_apply_begin", "patch_apply_end":
            guard let call else { return }
            if kind.hasSuffix("_begin") { executing.insert(call) } else { executing.remove(call) }
            guard !pending.isEmpty || !anonymous.isEmpty else { return }
            release(call)
            settle()
        case "token_count":
            guard let info = payload["info"] as? Event,
                let last = info["last_token_usage"] as? Event,
                let n = last["output_tokens"] as? Int, n >= 0, n <= 10_000_000
            else { return }
            let total = (info["total_token_usage"] as? Event).map { TokenTotals.parsed($0, provider: .codex) }
            if live {
                if total == nil || total != cumulative {
                    counts.append((stamp, n))
                    let sample = TokenTotals.parsed(last, provider: .codex)
                    recorded = hasUsage ? TokenTotals.sum([recorded, sample]) : sample
                }
                hasUsage = true
            }
            cumulative = total
        default: break
        }
    }

    // Look back a bounded distance, one chunk at a time, for the latest start event.
    private mutating func recover(file: FileHandle, edge: UInt64, since: Date, clock: ISO8601DateFormatter) throws {
        let reach: UInt64 = 32 * 1024 * 1024
        let chunk: UInt64 = 1024 * 1024
        let overlap = 4096
        let floor: UInt64 = edge > reach ? edge - reach : 0
        // Quotes inside logged text are escaped, so these match only real JSON values.
        let markers: [Data] = [Data("\"task_started\"".utf8), Data("\"turn_started\"".utf8)]
        var end = edge
        while end > floor {
            let begin: UInt64 = end - floor > chunk ? end - chunk : floor
            try file.seek(toOffset: begin)
            let data: Data = try file.read(upToCount: Int(end - begin) + overlap) ?? Data()
            end = begin
            var hit: Int?
            for marker in markers {
                if let found = data.range(of: marker, options: .backwards) {
                    hit = max(hit ?? found.lowerBound, found.lowerBound)
                }
            }
            guard let hit else { continue }
            var first = data.startIndex
            if let newline = data[..<hit].lastIndex(of: 10) { first = newline + 1 } else if begin > 0 { continue }  // The overlap of the next chunk covers this line.
            guard let stop = data[hit...].firstIndex(of: 10) else { return }
            guard let row = try? JSONSerialization.jsonObject(with: data[first..<stop]) as? Event,
                row["type"] as? String == "event_msg",
                let payload = row["payload"] as? Event, let kind = payload["type"] as? String,
                kind == "task_started" || kind == "turn_started",
                let iso = row["timestamp"] as? String, let stamp = clock.date(from: iso)
            else { return }
            let begun: Date? = (payload["started_at"] as? Double).map(Date.init(timeIntervalSince1970:))
            let value: Date = begun ?? stamp
            guard value >= since else { return }
            start = value
            turn = knownTurn(payload)
            return
        }
    }

    mutating func refresh(path: String, agent: String, since: Date, now: Date, clock: ISO8601DateFormatter) throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: path)
        guard let size = attrs[.size] as? UInt64, let number = attrs[.systemFileNumber] as? UInt64 else { return }
        let limit: UInt64 = 12 * 1024 * 1024
        if number != inode || size < offset || size - offset > limit {
            self = Rollout()
            inode = number
            if size > limit {
                offset = size - limit
                tail = true
                edge = offset
            }
        }
        touched = attrs[.modificationDate] as? Date ?? .distantPast
        ranges.removeAll { now.timeIntervalSince($0.end) > ActivityWindow.span }
        counts.removeAll { now.timeIntervalSince($0.0) > 60 }
        guard offset < size else { return }
        let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? file.close() }
        try file.seek(toOffset: offset)
        let data = try file.read(upToCount: Int(size - offset)) ?? Data()
        var pos = data.startIndex
        while let end = data[pos...].firstIndex(of: 10) {
            let line = data[pos..<end]
            if line.count < 512 * 1024 { ingest(line, agent: agent, since: since, clock: clock) }
            pos = end + 1
        }
        // Do not advance past a partially written JSONL line.
        offset += UInt64(pos)

        if let from = edge {
            if start != nil {
                edge = nil
            } else if activePhases.contains(phase) {
                edge = nil
                try? recover(file: file, edge: from, since: since, clock: clock)
            }
        }
    }
}

// Internal so that fixture tests can scan a growing log with one cache.
final class CodexReader: @unchecked Sendable {
    private var cache = [String: Rollout]()
    private let lock = NSLock()
    private let clock = ISO8601DateFormatter()
    private let root: URL
    private var last = [Session]()

    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")) {
        self.root = root
    }

    func scan(now: Date) -> [Session] {
        lock.lock()
        defer { lock.unlock() }
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard
            sqlite3_open_v2(root.appendingPathComponent("state_5.sqlite").path, &db, SQLITE_OPEN_READONLY, nil)
                == SQLITE_OK
        else { return stale() }
        sqlite3_busy_timeout(db, 60)
        let hasModel =
            sqlite3_table_column_metadata(db, nil, "threads", "model", nil, nil, nil, nil, nil) == SQLITE_OK
        let sql = """
            SELECT id,rollout_path,coalesce(nullif(name,''),nullif(title,''),''),cwd,updated_at,
                   created_at,agent_path,source,\(hasModel ? "model" : "NULL")
            FROM threads WHERE archived=0 ORDER BY updated_at DESC
            """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return stale() }
        func field(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
        var result: [Session] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { return stale() }
            let updated = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
            if result.count >= 3 && now.timeIntervalSince(updated) > 86400 { break }
            let id = field(0)
            let path = field(1)
            let cwd = field(3)
            let agent = field(6)
            guard path.hasPrefix(root.path + "/sessions/"), path.hasSuffix(".jsonl") else { continue }
            if cwd.contains("/AgentLuna-") { continue }
            // Spawned threads may lack an agent path, so the source alone can prove a parent.
            var parent: String?
            if let src = try? JSONSerialization.jsonObject(with: Data(field(7).utf8)) as? Event,
                let sub = src["subagent"] as? Event, let spawn = sub["thread_spawn"] as? Event,
                let owner = spawn["parent_thread_id"] as? String
            {
                parent = Provider.codex.rawValue + owner
            }
            let isChild = parent != nil || !agent.isEmpty
            let since = isChild ? Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5)) : Date.distantPast
            var log = cache[id] ?? Rollout()
            do {
                try autoreleasepool {
                    try log.refresh(path: path, agent: agent, since: since, now: now, clock: clock)
                }
            } catch {
                log = Rollout()
            }
            cache[id] = log
            let name = field(2).split(whereSeparator: { $0.isNewline }).first.map(String.init) ?? ""
            let fallback =
                agent.isEmpty
                ? URL(fileURLWithPath: cwd).lastPathComponent : String(agent.split(separator: "/").last ?? "Codex")
            let title = String((name.isEmpty ? fallback : name).prefix(90))
            let stamp = log.updated == .distantPast ? updated : log.updated
            var phase = log.phase
            // A request writes nothing while it waits for the user, so silence is normal there.
            let seen: Date = max(max(updated, stamp), log.touched)
            // An open call can also be silent for long; cap it because a crash looks the same.
            let busy = !log.calls.isEmpty || !log.executing.isEmpty
            let quiet: TimeInterval = phase != .running ? 86400 : busy ? 3600 : 600
            if activePhases.contains(phase), now.timeIntervalSince(seen) > quiet { phase = .unknown }
            let cutoff = now.addingTimeInterval(-ActivityWindow.span)
            var intervals = log.ranges.filter { $0.end >= cutoff }
            if let start = log.start, activePhases.contains(phase) {
                let end = phase == .running ? now : stamp
                if end > start && end >= cutoff { intervals.append(DateInterval(start: start, end: end)) }
            }
            var tokens: Int?
            if log.hasUsage {
                var sum = 0
                for (date, n) in log.counts where now.timeIntervalSince(date) <= 60 { sum += n }
                tokens = sum
            }
            var totals = log.recorded
            if !isChild, let cumulative = log.cumulative, cumulative.output != nil {
                totals = cumulative
            } else if log.tail {
                totals.partial = true
            }
            var note = ""
            if phase == .unknown {
                note = "Status unavailable"
            } else if !log.anonymous.isEmpty {
                note = "Unconfirmed wait · last log " + stamp.formatted(date: .abbreviated, time: .standard)
            } else if isChild {
                note = "Subagent"
            }
            result.append(
                Session(
                    id: id, provider: .codex, title: agent.isEmpty ? title : fallback, phase: phase,
                    started: log.start,
                    updated: stamp, tokens: tokens, totals: totals, intervals: intervals, cwd: cwd,
                    note: note, cli: field(7) == "cli", parent: parent,
                    tool: activePhases.contains(phase) ? log.tool : nil, recentTools: log.recentTools,
                    request: log.requestText, rolloutPath: field(7) == "cli" ? path : nil,
                    model: field(8).isEmpty ? nil : String(field(8).prefix(80)),
                    threadTitle: isChild || name.isEmpty ? nil : name))
        }
        let ids = Set(result.map(\.id))
        cache = cache.filter { ids.contains($0.key) }
        last = result
        return result
    }

    private func stale() -> [Session] {
        last.map { row in
            var value = row
            value.phase = .unknown
            value.note = "Refresh failed"
            value.tokens = nil
            value.totals.partial = true
            return value
        }
    }
}

private let codexReader = CodexReader()
// `base` replaces ~/.codex in fixture tests and starts with an empty cache.
func readCodex(now: Date, base: URL? = nil) -> [Session] {
    if let base { return CodexReader(root: base).scan(now: now) }
    return codexReader.scan(now: now)
}
