import Darwin
import Foundation

private typealias ClaudeJSON = [String: Any]

private let claudeISO: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()

private struct ClaudeLog {
    var custom: String?
    var ai: String?
    var cwd: String?
    var cli = true
    var model: String?
    var requestText = ""
    var recentTools: [String] = []
    var tools = [String: (name: String, opened: Date)]()
    var start: Date?
    var end: Date?
    var metaStart: Date?
    var phase: Phase = .unknown
    var intervals: [DateInterval] = []
    var usage: [String: (Date, TokenTotals)] = [:]
    var truncated = false
    var totals: TokenTotals {
        var total = TokenTotals.sum(usage.values.map { $0.1 })
        total.partial = total.partial || truncated
        return total
    }

    var title: String? { custom ?? ai }

    // Sorted names of open calls. A call opened before the current process started can never finish.
    func openTools(since began: Date?) -> [String] {
        tools.values.filter { $0.opened >= began ?? .distantPast }.map { $0.name }.sorted()
    }

    // Only a short request excerpt stays in RAM. Do not collect tool payloads or assistant text.
    // May be called repeatedly with successive chunks of the same file.
    mutating func parse(_ data: Data, since cutoff: Date, sidechain: Bool) {
        for line in data.split(separator: 10) where line.count < 1_000_000 {
            guard let row = try? JSONSerialization.jsonObject(with: line) as? ClaudeJSON,
                let kind = row["type"] as? String, sidechain || row["isSidechain"] as? Bool != true
            else { continue }
            if kind == "custom-title" { custom = row["customTitle"] as? String }
            if kind == "ai-title" { ai = row["aiTitle"] as? String }
            guard kind == "assistant" || kind == "user" || (row["subtype"] as? String == "turn_duration"),
                let stamp = row["timestamp"] as? String, let time = claudeISO.date(from: stamp)
            else { continue }
            cwd = row["cwd"] as? String ?? cwd
            cli = row["entrypoint"] as? String != "claude-desktop"
            let message = row["message"] as? ClaudeJSON
            if kind == "user" {
                let blocks = message?["content"] as? [ClaudeJSON]
                for block in blocks ?? [] {
                    if let id = block["tool_use_id"] as? String { tools[id] = nil }
                }
                let text =
                    message?["content"] as? String ?? blocks?.first(where: { $0["type"] as? String == "text" })?[
                        "text"] as? String ?? ""
                let ended = phase == .done || phase == .failed || phase == .idle
                if text.hasPrefix("[Request interrupted by user"), text.hasSuffix("]") {
                    // Written by the CLI, not a request: close the open turn and keep its request text.
                    if let opened = metaStart {
                        start = opened
                        metaStart = nil
                    } else if ended {
                        continue
                    }
                    tools.removeAll()
                    phase = .idle
                } else {
                    if row["toolUseResult"] != nil
                        || blocks?.contains(where: { $0["type"] as? String == "tool_result" }) == true
                    {
                        // A result is progress: without this a turn looks stale right after a long tool.
                        if !ended { end = time }
                        continue
                    }
                    if row["isMeta"] as? Bool == true {
                        // Mid-turn meta rows are noise; after a finished turn one may open the next turn.
                        if ended { metaStart = time }
                        continue
                    }
                    phase = .unknown
                    requestText = String(text.prefix(400))
                    tools.removeAll()
                    recentTools.removeAll()
                    start = time
                    metaStart = nil
                }
            } else if kind == "assistant" {
                if let name = message?["model"] as? String, !name.hasPrefix("<") { model = String(name.prefix(80)) }
                for block in message?["content"] as? [ClaudeJSON] ?? [] {
                    if block["type"] as? String == "tool_use", let id = block["id"] as? String,
                        let name = block["name"] as? String
                    {
                        let label = String(name.prefix(48))
                        tools[id] = (name: label, opened: time)
                        recentTools = Array((recentTools + [label]).suffix(6))
                    }
                }
                if let opened = metaStart {
                    start = opened
                    metaStart = nil
                }
                if let id = message?["id"] as? String,
                    let fields = message?["usage"] as? ClaudeJSON
                {
                    let sample = TokenTotals.parsed(fields, provider: .claude)
                    if time >= cutoff {
                        usage[id] = (time, sample.mergingSnapshot(usage[id]?.1 ?? TokenTotals()))
                    } else {
                        truncated = true
                    }
                }
                if row["isApiErrorMessage"] as? Bool == true {
                    phase = .failed
                } else {
                    phase = message?["stop_reason"] as? String == "end_turn" ? .done : .unknown
                }
            } else if phase != .failed && phase != .idle {
                phase = .done
                if let ms = row["durationMs"] as? Double, ms > 0 {
                    start = time.addingTimeInterval(-ms / 1000)
                }
            }
            end = time
            if phase == .done || phase == .failed || phase == .idle, let start, start < time, time >= cutoff {
                // A single model response can produce multiple blocks and a final turn_duration.
                if let last = intervals.last, last.end >= start.addingTimeInterval(-1) {
                    intervals.removeLast()
                    intervals.append(DateInterval(start: min(start, last.start), end: max(time, last.end)))
                } else {
                    intervals.append(DateInterval(start: start, end: time))
                }
            }
        }
        if usage.values.contains(where: { $0.0 < cutoff }) { truncated = true }
        usage = usage.filter { $0.value.0 >= cutoff }
        intervals.removeAll { $0.end < cutoff }
    }
}

private struct ClaudeEntry {
    var modified: Date
    var size: UInt64
    var inode: UInt64
    var offset: UInt64  // First byte not parsed yet; always just after a newline.
    var log: ClaudeLog
}

// Internal so that fixture tests can scan repeatedly with one cache.
final class ClaudeReader: @unchecked Sendable {
    private let root: URL
    private let fm = FileManager.default
    private let limit: UInt64 = 2_000_000
    private var cache: [URL: ClaudeEntry] = [:]
    private var files: [URL] = []
    private var known = Set<String>()
    private var lastScan = Date.distantPast
    private let lock = NSLock()
    private let procDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return f
    }()

    // Kernel start time of each live session's process, refreshed by sessions().
    private var starts: [String: Date] = [:]
    private let processStart: Date?

    init(
        root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude"),
        processStart: Date? = nil
    ) {
        self.root = root
        self.processStart = processStart
    }

    private func list(_ directory: URL) -> [URL] {
        (try? fm.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey],
            options: .skipsHiddenFiles)) ?? []
    }

    private func sessions() -> [String: ClaudeJSON] {
        var result: [String: ClaudeJSON] = [:]
        starts.removeAll()
        for url in list(root.appendingPathComponent("sessions")) where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                let d = try? JSONSerialization.jsonObject(with: data) as? ClaudeJSON,
                let id = d["sessionId"] as? String, let pid = d["pid"] as? Int32, pid > 0
            else { continue }
            var info = proc_bsdinfo()
            let n = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, n) == n else { continue }
            if let stamp = d["procStart"] as? String, let date = procDate.date(from: stamp),
                abs(date.timeIntervalSince1970 - Double(info.pbi_start_tvsec)) > 2
            {
                continue
            }
            result[id] = d
            let began =
                processStart
                ?? Date(
                    timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000)
            // Two processes may share a session; a child may belong to the older one.
            starts[id] = min(began, starts[id] ?? began)
        }
        return result
    }

    private func log(_ url: URL, now: Date) -> ClaudeLog? {
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
            let modified = attrs[.modificationDate] as? Date
        else { return nil }
        let size: UInt64 = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let inode: UInt64 = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let old = cache[url]
        if let old, old.modified == modified, old.size == size, old.inode == inode { return old.log }
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        let cutoff = now.addingTimeInterval(-ActivityWindow.span)
        let sidechain = url.deletingLastPathComponent().lastPathComponent == "subagents"
        do {
            let length = try file.seekToEnd()

            // Appended file: parse only the new complete lines.
            if var entry = old, entry.inode == inode, size > entry.size, entry.offset > 0,
                length >= entry.offset, length - entry.offset < limit
            {
                let base = entry.offset - 1
                try file.seek(toOffset: base)
                if let data = try file.read(upToCount: Int(length - base)), data.first == 10 {
                    if let last = data.lastIndex(of: 10), last > data.startIndex {
                        entry.log.parse(data.prefix(through: last), since: cutoff, sidechain: sidechain)
                        entry.offset = base + UInt64(last - data.startIndex) + 1
                    }
                    entry.modified = modified
                    entry.size = size
                    cache[url] = entry
                    return entry.log
                }
            }

            // New, replaced, truncated or far-behind file: parse the tail.
            let base = length - min(length, limit)
            try file.seek(toOffset: base)
            guard let data = try file.read(upToCount: Int(limit)) else { return nil }
            var chunk = data
            if base > 0, let first = data.firstIndex(of: 10) { chunk = data.suffix(from: first + 1) }
            guard let last = chunk.lastIndex(of: 10) else { return old?.log }
            var result = ClaudeLog()
            result.truncated = base > 0
            result.parse(chunk.prefix(through: last), since: cutoff, sidechain: sidechain)
            cache[url] = ClaudeEntry(
                modified: modified, size: size, inode: inode,
                offset: base + UInt64(last - data.startIndex) + 1, log: result)
            return result
        } catch { return old?.log }
    }

    func scan(_ now: Date) -> [Session] {
        lock.lock()
        defer { lock.unlock() }
        let live = sessions()
        let ids = Set(live.keys)
        let cutoff = now.addingTimeInterval(-86400)
        // A new live session triggers one immediate listing; if its log is missing, wait for the next interval.
        if now.timeIntervalSince(lastScan) >= 15 || !ids.isSubset(of: known) {
            let project = root.appendingPathComponent("projects")
            let indexed: [(URL, Date)] = list(project).flatMap { list($0) }.filter { $0.pathExtension == "jsonl" }
                .map {
                    (
                        $0,
                        (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                            ?? Date.distantPast
                    )
                }
                .sorted { $0.1 > $1.1 }
            files = indexed.enumerated().compactMap { i, pair in
                i < 3 || pair.1 >= cutoff || ids.contains(pair.0.deletingPathExtension().lastPathComponent)
                    ? pair.0 : nil
            }
            // Compare paths: a directory URL keeps its trailing slash and never equals a file URL.
            let keep = Set(files.map(\.path))
            cache = cache.filter { url, _ in
                let owner = url.deletingLastPathComponent().deletingLastPathComponent().path + ".jsonl"
                return keep.contains(url.path) || keep.contains(owner)
            }
            known = ids
            lastScan = now
        }
        var logs: [String: ClaudeLog] = [:]
        for file in files {
            let id = file.deletingPathExtension().lastPathComponent
            if logs[id] == nil { logs[id] = autoreleasepool { log(file, now: now) } }
        }
        var output: [Session] = []
        for id in Set(logs.keys).union(ids) {
            let d = live[id]
            let log = logs[id] ?? ClaudeLog()
            func date(_ key: String) -> Date? {
                (d?[key] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
            }
            let state = d?["status"] as? String
            var phase = log.phase
            switch state {
            case "running", "busy", "working", "active", "processing": phase = .running
            case "waiting", "waiting_for_input", "needs_input": phase = .waiting
            case "approval", "needs_permission", "waiting_for_approval", "permission_required": phase = .approval
            case "idle": if phase == .unknown { phase = .idle }
            case "error", "failed": phase = .failed
            default: break
            }
            let tools = log.openTools(since: starts[id])
            if d != nil && tools.contains("AskUserQuestion") && (phase == .running || phase == .waiting) {
                phase = .waiting
            }
            let active = phase == .running || phase == .approval || phase == .waiting
            // Idle process heartbeats are not completion events.
            let heartbeat = date("statusUpdatedAt") ?? date("updatedAt") ?? starts[id] ?? .distantPast
            let updated = active ? max(log.end ?? .distantPast, heartbeat) : (log.end ?? heartbeat)
            guard updated != .distantPast else { continue }
            let cwd = d?["cwd"] as? String ?? log.cwd
            // Token Ledger / CodexBar runs a short-lived CLI quota check, not a user task.
            if let cwd, cwd.contains("/CodexBar/ClaudeProbe") { continue }
            let project = cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Claude Code"
            let title = log.title ?? (d?["name"] as? String) ?? (project + " · " + String(id.prefix(5)))
            let requested = date("promptedAt") ?? date("startedAt")
            let start = active ? [requested, log.start].compactMap { $0 }.max() : log.start
            let recent = log.usage.values.filter { now.timeIntervalSince($0.0) < 60 && $0.0 <= now }
            var spans = log.intervals.filter { now.timeIntervalSince($0.end) <= ActivityWindow.span }
            if active, let start {
                let stop = phase == .running ? now : min(updated, now)
                if start < stop { spans.append(DateInterval(start: start, end: stop)) }
            }
            output.append(
                Session(
                    id: id, provider: .claude, title: String(title.prefix(100)), phase: phase,
                    started: start, updated: updated,
                    tokens: TokenTotals.sum(recent.map { $0.1 }).output, totals: log.totals,
                    intervals: spans, pid: d?["pid"] as? Int32, cwd: cwd,
                    note: d == nil ? "Claude Code · Local history" : "Claude Code · Session status",
                    cli: (d?["entrypoint"] as? String).map { $0 != "claude-desktop" } ?? log.cli,
                    tool: active ? tools.first : nil, recentTools: log.recentTools, request: log.requestText,
                    model: log.model, threadTitle: log.title ?? (d?["name"] as? String)))
        }
        let parents = Dictionary(output.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for file in files {
            let base = file.deletingPathExtension()
            guard let owner = parents[base.lastPathComponent] else { continue }
            output += children(of: owner, in: base.appendingPathComponent("subagents"), now: now, cutoff: cutoff)
        }
        return output.sorted { $0.updated > $1.updated }.enumerated().compactMap { i, item in
            let active = item.phase == .running || item.phase == .waiting || item.phase == .approval
            return i < 3 || item.updated >= cutoff || active || item.pid != nil ? item : nil
        }
    }

    private func children(of owner: Session, in directory: URL, now: Date, cutoff: Date) -> [Session] {
        // Children may outlive the parent's turn, so only the parent's process matters, not its phase.
        let began = starts[owner.id]
        guard began != nil || owner.updated >= cutoff else { return [] }
        var output: [Session] = []
        for meta in list(directory) where meta.lastPathComponent.hasSuffix(".meta.json") {
            guard
                let modified = try? meta.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate,
                modified >= cutoff || began != nil,
                let data = try? Data(contentsOf: meta), data.count < 65536,
                let d = try? JSONSerialization.jsonObject(with: data) as? ClaudeJSON,
                (d["spawnDepth"] as? Int ?? 1) == 1
            else { continue }
            let url = meta.deletingPathExtension().deletingPathExtension().appendingPathExtension("jsonl")
            guard let child = log(url, now: now), let stamp = child.end, stamp >= cutoff else { continue }
            let tools = child.openTools(since: began)
            let phase: Phase
            switch child.phase {
            case .done, .failed, .idle: phase = child.phase  // The child's own log outranks "finished".
            default:
                if d["finished"] as? Bool == true {
                    phase = .idle
                } else {
                    // A child silent since before this process started died with the previous process.
                    let current = began.map { stamp >= $0 } ?? false
                    // Nothing is logged while a tool runs, so an open call earns a longer grace period.
                    let quiet: TimeInterval = tools.isEmpty ? 90 : 600
                    phase = current && now.timeIntervalSince(stamp) < quiet ? .running : .unknown
                }
            }
            let task = (d["description"] as? String) ?? (d["agentType"] as? String) ?? "Subagent"
            let childID = owner.id + "/" + url.deletingPathExtension().lastPathComponent
            var intervals = child.intervals
            if phase == .running, let start = child.start, start < now {
                intervals.append(DateInterval(start: start, end: now))
            }
            let tokens = child.usage.values.filter { now.timeIntervalSince($0.0) < 60 }
            output.append(
                Session(
                    id: childID, provider: .claude, title: String(task.prefix(88)), phase: phase,
                    started: child.start, updated: stamp,
                    tokens: TokenTotals.sum(tokens.map { $0.1 }).output, totals: child.totals,
                    intervals: intervals, pid: owner.pid, cwd: owner.cwd, note: "Subagent", cli: owner.cli,
                    parent: Provider.claude.rawValue + owner.id, tool: phase == .running ? tools.first : nil,
                    recentTools: child.recentTools, request: child.requestText, model: child.model))
        }
        return output
    }
}

private let claudeReader = ClaudeReader()
// `base` replaces ~/.claude in fixture tests and starts with an empty cache.
// `processStart` overrides the kernel's process start time and only applies with `base`.
func readClaude(now: Date, base: URL? = nil, processStart: Date? = nil) -> [Session] {
    if let base { return ClaudeReader(root: base, processStart: processStart).scan(now) }
    return claudeReader.scan(now)
}
