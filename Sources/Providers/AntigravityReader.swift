import Foundation
import SQLite3

/// `failed` names the stores whose index could not be read in this scan. Their rows are the last known values, if any.
/// A store that is absent or readable but empty is not a failure.
struct AgyScan {
    var rows: [Session]
    var failed: [String]
}

// Read only the summary index and recent step metadata. Never load prompts, responses or tool payloads.
private enum AgyReader {
    typealias DB = OpaquePointer

    enum Outcome<T> { case missing, failed, value(T) }

    static let lock = NSLock()
    // Last successful rows of each store, guarded by `lock`.
    static var last = [String: [Session]]()

    /// Identity of a file, nil when it does not exist, empty when it cannot be inspected.
    static func stamp(_ path: String) -> [Int]? {
        var s = stat()
        guard stat(path, &s) == 0 else { return errno == ENOENT || errno == ENOTDIR ? nil : [] }
        return [Int(s.st_ino), Int(s.st_size), s.st_mtimespec.tv_sec, s.st_mtimespec.tv_nsec]
    }

    static func active(_ path: String) -> Bool {
        ["-wal", "-shm", "-journal"].contains { FileManager.default.fileExists(atPath: path + $0) }
    }

    /// Runs `body` on a short-lived read-only connection. `body` returns nil on any SQLite error.
    static func read<T>(_ path: String, timeout: Int32, _ body: (DB) -> T?) -> Outcome<T> {
        // The app can open or close the database between the sidecar check and the read, so try twice.
        for _ in 0..<2 {
            guard let before = stamp(path) else { return .missing }
            // Apple's read-only SQLite cannot create the missing sidecars of a checkpointed WAL.
            // Use a short-lived immutable snapshot only for closed databases with no sidecars.
            let live = active(path)
            let name = URL(fileURLWithPath: path).absoluteString + (live ? "?mode=ro" : "?mode=ro&immutable=1")
            var handle: DB?
            defer { sqlite3_close(handle) }
            guard
                sqlite3_open_v2(name, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI, nil)
                    == SQLITE_OK,
                let db = handle
            else { continue }
            sqlite3_busy_timeout(db, timeout)
            guard let value = body(db) else { continue }
            // An immutable connection does not notice writes, so discard a snapshot that may be torn.
            if !live && (active(path) || stamp(path) != before) { continue }
            return .value(value)
        }
        return .failed
    }

    static func text(_ row: DB, _ column: Int32) -> String {
        sqlite3_column_text(row, column).map { String(cString: $0) } ?? ""
    }

    /// nil means the schema could not be read, which is different from an absent column.
    static func hasColumn(_ db: DB, _ column: String) -> Bool? {
        switch sqlite3_table_column_metadata(db, nil, "conversation_summaries", column, nil, nil, nil, nil, nil) {
        case SQLITE_OK: return true
        case SQLITE_ERROR: return false
        default: return nil
        }
    }

    /// Phases that must not outlive the last recorded update.
    static func aged(_ phase: Phase, _ age: TimeInterval) -> Phase {
        (phase == .running && age >= 300) || (phase == .waiting && age >= 86400) ? .unknown : phase
    }

    static func addNote(_ item: inout Session, _ note: String) {
        item.note = item.note.isEmpty ? note : note + " · " + item.note
    }

    /// Call with `lock` held.
    struct StepBatch {
        var terminal: Phase?
        var samples: [(time: Date, tokens: Int?)] = []

        func applying(to row: Session, now: Date) -> Session {
            var item = row
            if row.phase == .idle, let terminal { item.phase = terminal }
            var end = item.phase == .running ? now : min(item.updated, now)
            for (time, tokens) in samples where time <= now {
                let age = now.timeIntervalSince(time)
                if age > ActivityWindow.span { break }
                if let tokens {
                    item.totals.output = (item.totals.output ?? 0) + tokens
                    item.totals.partial = true
                }
                if age <= 60, let tokens { item.tokens = (item.tokens ?? 0) + tokens }
                if end > time {
                    item.intervals.append(DateInterval(start: max(time, end.addingTimeInterval(-60)), end: end))
                }
                end = time
            }
            return item
        }
    }

    struct CachedSteps {
        let stamp: [Int]
        let updated: Date
        let readAt: Date
        let batch: StepBatch
    }
    static var stepCache: [String: CachedSteps] = [:]

    // Only reuse decoded samples for closed databases. WAL, journal and in-flight
    // writes always take the live path. Never retain the raw metadata.
    static func steps(_ path: String, row: Session, now: Date) -> Outcome<StepBatch> {
        let before = stamp(path)
        let canCache = before?.isEmpty == false && !active(path)
        if canCache, let saved = stepCache[path], saved.stamp == before,
            saved.updated == row.updated, saved.readAt <= now
        {
            return .value(saved.batch)
        }
        stepCache[path] = nil
        let result = read(path, timeout: 50) {
            decodeSteps(db: $0, recent: now.timeIntervalSince(row.updated) < ActivityWindow.span, now: now)
        }
        if case .value(let batch) = result, canCache, let before, stamp(path) == before, !active(path) {
            stepCache[path] = CachedSteps(stamp: before, updated: row.updated, readAt: now, batch: batch)
        }
        return result
    }

    static func summaries(_ root: URL, cli: Bool, now: Date, includeMirrors: Bool) -> (
        rows: [Session], failed: Bool
    ) {
        let path = root.appendingPathComponent("conversation_summaries.db").path
        // Mirrored CLI rows must never consume the native Desktop history limit.
        let outcome: Outcome<[Session]> = read(path, timeout: 200) { db in
            guard let native = index(db, cli: cli, now: now) else { return nil }
            guard !cli && includeMirrors else { return native }
            guard let mirrors = index(db, cli: false, now: now, mirrors: true) else { return nil }
            return native + mirrors
        }
        switch outcome {
        case .missing:
            last[path] = nil
            return ([], false)
        case .failed:
            let rows = (last[path] ?? []).map { old -> Session in
                var item = old
                item.phase = aged(old.phase, now.timeIntervalSince(old.updated))
                item.tokens = nil
                addNote(&item, "Refresh failed")
                return item
            }
            return (rows, true)
        case .value(let found):
            let previous = Dictionary((last[path] ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let rows = found.map { row -> Session in
                let file = root.appendingPathComponent("conversations/\(row.id).db").path
                switch steps(file, row: row, now: now) {
                case .missing: return row
                case .value(let batch): return batch.applying(to: row, now: now)
                case .failed:
                    var item = row
                    if let old = previous[row.id] {
                        item.intervals = old.intervals
                        if row.phase == .idle && old.updated == row.updated
                            && (old.phase == .done || old.phase == .failed)
                        {
                            item.phase = old.phase
                        }
                    }
                    addNote(&item, "Step refresh failed")
                    return item
                }
            }
            last[path] = rows
            return (rows, false)
        }
    }

    static func index(_ db: DB, cli: Bool, now: Date, mirrors: Bool = false) -> [Session]? {
        guard let waiting = hasColumn(db, "has_waiting_steps"),
            let spawned = hasColumn(db, "spawner_conversation_id")
        else { return nil }
        // Keep Desktop mirrors when the CLI store is absent. Merge by conversation ID below.
        let query = """
            SELECT conversation_id, substr(title,1,120), status, unixepoch(last_user_input_time),
                   unixepoch(last_modified_time), killed, workspace_uris, source, \(waiting ? "has_waiting_steps" : "0")
                 , COALESCE(NULLIF(parent_conversation_id,''), \(spawned ? "spawner_conversation_id" : "NULL"))
            FROM conversation_summaries WHERE step_count > 0
              AND (\(cli ? 1 : 0) = 1 OR (substr(coalesce(source,''),-4) = '_CLI') = \(mirrors ? 1 : 0))
            ORDER BY last_modified_time DESC LIMIT 80
            """
        var q: DB?
        guard sqlite3_prepare_v2(db, query, -1, &q, nil) == SQLITE_OK, let q else { return nil }
        defer { sqlite3_finalize(q) }
        var result = [Session]()
        while true {
            let code = sqlite3_step(q)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { return nil }
            let id = text(q, 0)
            let updated = Date(timeIntervalSince1970: sqlite3_column_double(q, 4))
            let age = now.timeIntervalSince(updated)
            guard UUID(uuidString: id) != nil, updated.timeIntervalSince1970 > 0, age >= -15 else { continue }
            if result.count >= 3 && age > 86400 { break }
            let raw = text(q, 2)
            var phase: Phase
            if sqlite3_column_int(q, 5) != 0 {
                phase = .failed
            }
            // Nothing is written while a step waits for the user, so silence is normal there.
            else if sqlite3_column_int(q, 8) != 0 && age < 86400 {
                phase = .waiting
            } else if raw == "CASCADE_RUN_STATUS_RUNNING" {
                phase = .running
            } else if raw == "CASCADE_RUN_STATUS_IDLE" {
                phase = .idle
            } else {
                phase = .unknown
            }
            phase = aged(phase, age)
            let start = Date(timeIntervalSince1970: sqlite3_column_double(q, 3))
            let paths = try? JSONDecoder().decode([String].self, from: Data(text(q, 6).utf8))
            let workspace = paths?.compactMap { URL(string: $0) }.first(where: { $0.isFileURL })
            let name = text(q, 1).trimmingCharacters(in: .whitespacesAndNewlines)
            let title = name.isEmpty ? (workspace?.lastPathComponent ?? "Antigravity") + " · " + id.prefix(6) : name
            var item = Session(
                id: id, provider: .agy, title: title, phase: phase,
                started: start.timeIntervalSince1970 > 0 && start <= updated ? start : nil,
                updated: updated, cwd: workspace?.path,
                note: phase == .waiting ? "Waiting step · reason unavailable" : "",
                cli: cli || text(q, 7).hasSuffix("_CLI"), threadTitle: name.isEmpty ? nil : name)
            let parent = text(q, 9)
            if parent != id && UUID(uuidString: parent) != nil { item.parent = Provider.agy.rawValue + parent }
            result.append(item)
        }
        return result
    }

    // In step metadata, 1.1 is the step timestamp, and 9.10 is the recorded output count.
    static func number(_ bytes: ArraySlice<UInt8>, _ field: Int, _ inner: Int? = nil) -> Int? {
        var b = bytes
        func integer() -> Int? {
            var n = 0
            for shift in stride(from: 0, through: 56, by: 7) {
                guard let byte = b.popFirst() else { return nil }
                n |= Int(byte & 127) << shift
                if byte < 128 { return n }
            }
            return nil
        }
        while !b.isEmpty, let tag = integer() {
            let match = tag >> 3 == field
            switch tag & 7 {
            case 0:
                if match && inner == nil { return integer() }
                // An unrelated signed value can legally occupy ten bytes.
                guard let last = b.prefix(10).firstIndex(where: { $0 < 128 }),
                    last - b.startIndex < 9 || b[last] <= 1
                else { return nil }
                b = b[(last + 1)...]
            case 1: b = b.dropFirst(8)
            case 2:
                guard let count = integer(), count <= b.count else { return nil }
                if match, let inner { return number(b.prefix(count), inner) }
                b = b.dropFirst(count)
            case 5: b = b.dropFirst(4)
            default: return nil
            }
        }
        return nil
    }

    static func decodeSteps(db: DB, recent: Bool, now: Date) -> StepBatch? {
        var batch = StepBatch()
        let sql = """
            SELECT step_type, status, length(error_details), CASE WHEN length(metadata)<=65536 THEN metadata END
            FROM steps ORDER BY idx DESC LIMIT \(recent ? 1000 : 1)
            """
        var q: DB?
        guard sqlite3_prepare_v2(db, sql, -1, &q, nil) == SQLITE_OK, let q else { return nil }
        defer { sqlite3_finalize(q) }
        var first = true
        let cutoff = now.addingTimeInterval(-ActivityWindow.span)
        var budget = 2_000_000
        while true {
            let code = sqlite3_step(q)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { return nil }
            let kind = sqlite3_column_int(q, 0)
            if first {
                if sqlite3_column_int(q, 2) > 0 {
                    batch.terminal = .failed
                } else if kind == 15 && sqlite3_column_int(q, 1) == 3 {
                    batch.terminal = .done
                }
            }
            first = false
            guard recent else { break }
            // Missing, empty or oversized metadata says nothing about the older steps.
            guard let blob = sqlite3_column_blob(q, 3) else { continue }
            let n = Int(sqlite3_column_bytes(q, 3))
            budget -= n
            guard budget >= 0 else { break }
            let bytes = Array(UnsafeRawBufferPointer(start: blob, count: n))[...]
            guard let seconds = number(bytes, 1, 1) else { continue }
            let t = Date(timeIntervalSince1970: Double(seconds))
            if t < cutoff { break }
            let tokens = number(bytes, 9, 10).flatMap { $0 < 10_000_000 ? $0 : nil }
            batch.samples.append((t, tokens))
        }
        return batch
    }
}

func scanAgy(
    now: Date, base: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini")
) -> AgyScan {
    AgyReader.lock.lock()
    defer { AgyReader.lock.unlock() }
    var unique = [String: Session]()
    var retained = Set<String>()
    var failed = [String]()
    // The newest copy of a conversation wins. The CLI store is read first, so it wins ties.
    for folder in ["antigravity-cli", "antigravity"] {
        let store = AgyReader.summaries(
            base.appendingPathComponent(folder), cli: folder.hasSuffix("-cli"), now: now,
            includeMirrors: unique.isEmpty)
        if store.failed { failed.append(folder) }
        for row in store.rows {
            retained.insert(base.appendingPathComponent("\(folder)/conversations/\(row.id).db").path)
            if let old = unique[row.id], old.updated >= row.updated { continue }
            unique[row.id] = row
        }
    }
    AgyReader.stepCache = AgyReader.stepCache.filter { retained.contains($0.key) }
    let sorted = unique.values.sorted { $0.updated == $1.updated ? $0.id < $1.id : $0.updated > $1.updated }
    return AgyScan(rows: sorted, failed: failed)
}

func readAgy(
    now: Date, base: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini")
) -> [Session] {
    scanAgy(now: now, base: base).rows
}
