import Foundation
import SQLite3

/// A writable fixture database that uses a rollback journal, so an exclusive writer blocks readers.
final class Fixture {
    let db: OpaquePointer

    init(_ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        precondition(sqlite3_open(url.path, &handle) == SQLITE_OK)
        db = handle!
    }
    deinit { sqlite3_close(db) }

    func sql(_ statement: String) {
        let code = sqlite3_exec(db, statement, nil, nil, nil)
        precondition(code == SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    static func index(_ root: URL, _ folder: String) throws -> Fixture {
        let store = try Fixture(root.appendingPathComponent(folder + "/conversation_summaries.db"))
        store.sql(
            "CREATE TABLE conversation_summaries(conversation_id,title,status,last_user_input_time,last_modified_time,killed,workspace_uris,source,has_waiting_steps,parent_conversation_id,step_count)"
        )
        return store
    }

    static func steps(_ root: URL, _ folder: String, _ id: String) throws -> Fixture {
        let store = try Fixture(root.appendingPathComponent(folder + "/conversations/\(id).db"))
        store.sql("CREATE TABLE steps(idx,step_type,status,error_details,metadata)")
        return store
    }

    func add(_ id: String, _ time: Date, status: String = "RUNNING", source: String = "", waiting: Int = 0) {
        let t = Int(time.timeIntervalSince1970)
        sql(
            "INSERT INTO conversation_summaries VALUES ('\(id)','Task','CASCADE_RUN_STATUS_\(status)',datetime(\(t),'unixepoch'),datetime(\(t),'unixepoch'),0,'[]','\(source)',\(waiting),'',1)"
        )
    }

    func step(_ idx: Int, _ metadata: String, kind: Int = 1, status: Int = 1) {
        sql("INSERT INTO steps VALUES (\(idx),\(kind),\(status),NULL,\(metadata))")
    }

    /// The write creates the journal, so the reader sees a live database rather than an immutable one.
    func lock(_ table: String) { sql("BEGIN EXCLUSIVE; DELETE FROM \(table)") }
}

struct AgyChecks {
    static func main() throws {
        let top = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: top) }
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))

        try wal(top.appendingPathComponent("wal"), now)
        try phases(top.appendingPathComponent("phases"), now)
        try metadata(top.appendingPathComponent("metadata"), now)
        try deduplication(top.appendingPathComponent("dedup"), now)
        try indexFailure(top.appendingPathComponent("index"), now)
        try stepFailure(top.appendingPathComponent("steps"), now)

    }

    static func wal(_ root: URL, _ now: Date) throws {
        let parent = UUID().uuidString
        let child = UUID().uuidString
        var handles = [OpaquePointer]()
        defer { for h in handles { sqlite3_close(h) } }
        for path in ["antigravity", "antigravity-cli"] {
            let dir = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var db: OpaquePointer?
            precondition(
                sqlite3_open(dir.appendingPathComponent("conversation_summaries.db").path, &db) == SQLITE_OK)
            handles.append(db!)
            func sql(_ statement: String) { precondition(sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK) }
            sql("PRAGMA journal_mode=WAL")
            sql(
                "CREATE TABLE conversation_summaries(conversation_id,title,status,last_user_input_time,last_modified_time,killed,workspace_uris,source,has_waiting_steps,parent_conversation_id,step_count)"
            )
            let time = Int(now.timeIntervalSince1970) - 2
            sql(
                "INSERT INTO conversation_summaries VALUES ('\(child)','CLI','CASCADE_RUN_STATUS_RUNNING',datetime(\(time),'unixepoch'),datetime(\(time),'unixepoch'),0,'[]','CORTEX_TRAJECTORY_SOURCE_CLI',1,'\(parent)',1)"
            )
            if path == "antigravity" {
                sql(
                    "INSERT INTO conversation_summaries VALUES ('\(parent)','Desktop','CASCADE_RUN_STATUS_RUNNING',datetime(\(time),'unixepoch'),datetime(\(time),'unixepoch'),0,'[]','',0,'',1)"
                )
            }
        }
        let rows = readAgy(now: now, base: root)
        precondition(rows.count == 2)
        precondition(rows.contains { !$0.cli && $0.phase == .running })
        precondition(
            rows.contains { $0.cli && $0.phase == .waiting && $0.parent == Provider.agy.rawValue + parent })
        print("WAL / parent / mirrored rows / running / waiting OK")
    }

    static func phases(_ root: URL, _ now: Date) throws {
        let store = try Fixture.index(root, "antigravity")
        let long = UUID().uuidString
        let old = UUID().uuidString
        let quiet = UUID().uuidString
        store.add(long, now.addingTimeInterval(-61 * 60), waiting: 1)
        store.add(old, now.addingTimeInterval(-25 * 3600), waiting: 1)
        store.add(quiet, now.addingTimeInterval(-301))
        let rows = readAgy(now: now, base: root)
        func phase(_ id: String) -> Phase? { rows.first { $0.id == id }?.phase }
        precondition(phase(long) == .waiting)
        precondition(phase(old) == .unknown)
        precondition(phase(quiet) == .unknown)
        print("Long wait / expired wait / quiet run OK")
    }

    /// Step metadata as a blob literal: 1.1 is the timestamp, 9.10 is the output count.
    static func blob(_ time: Date, _ tokens: Int) -> String {
        func varint(_ value: Int) -> [UInt8] {
            var n = value
            var out = [UInt8]()
            while n > 127 {
                out.append(UInt8(n & 127) | 128)
                n >>= 7
            }
            return out + [UInt8(n)]
        }
        var stamp: [UInt8] = [0x08]
        stamp += varint(Int(time.timeIntervalSince1970))
        var usage: [UInt8] = [0x50]
        usage += varint(tokens)
        var bytes: [UInt8] = [0x0A, UInt8(stamp.count)]
        bytes += stamp
        bytes += [0x4A, UInt8(usage.count)]
        bytes += usage
        return "X'" + bytes.map { String(format: "%02X", $0) }.joined() + "'"
    }

    static func metadata(_ root: URL, _ now: Date) throws {
        let id = UUID().uuidString
        let store = try Fixture.index(root, "antigravity")
        store.add(id, now.addingTimeInterval(-2))
        let steps = try Fixture.steps(root, "antigravity", id)
        steps.step(8, "NULL")
        // An unrelated negative protobuf field precedes the timestamp and usage.
        let data = blob(now.addingTimeInterval(-10), 42)
        steps.step(7, "X'10" + String(repeating: "FF", count: 9) + "01" + data.dropFirst(2))
        steps.step(6, "zeroblob(65537)")
        steps.step(5, "X''")
        steps.step(4, blob(now.addingTimeInterval(-20), 8))
        steps.step(3, blob(now.addingTimeInterval(-3700), 100))
        // The scan ends at the first step outside the window, so the last one is not counted.
        steps.step(2, blob(now.addingTimeInterval(-86500), 100))
        steps.step(1, blob(now.addingTimeInterval(-30), 1000))
        let rows = readAgy(now: now, base: root)
        precondition(rows.count == 1)
        precondition(rows[0].tokens == 50)
        precondition(
            rows[0].intervals == [
                DateInterval(start: now.addingTimeInterval(-10), end: now),
                DateInterval(start: now.addingTimeInterval(-20), end: now.addingTimeInterval(-10)),
                DateInterval(start: now.addingTimeInterval(-80), end: now.addingTimeInterval(-20)),
            ])
        print("NULL / empty / oversized metadata OK")
    }

    static func deduplication(_ root: URL, _ now: Date) throws {
        let desktop = try Fixture.index(root, "antigravity")
        let cli = try Fixture.index(root, "antigravity-cli")
        let newerDesktop = UUID().uuidString
        let newerCLI = UUID().uuidString
        let tie = UUID().uuidString
        let mirrored = UUID().uuidString
        let similar = UUID().uuidString
        let early = now.addingTimeInterval(-20)
        let late = now.addingTimeInterval(-10)
        // An empty source passes the SQL filter in both stores, so only the merge can remove these.
        desktop.add(newerDesktop, late)
        cli.add(newerDesktop, early)
        desktop.add(newerCLI, early)
        cli.add(newerCLI, late)
        desktop.add(tie, late)
        cli.add(tie, late)
        desktop.add(mirrored, late, source: "SOURCE_CLI")
        desktop.add(similar, late, source: "SOURCE_XCLI")
        let rows = readAgy(now: now, base: root)
        func only(_ id: String) -> Session {
            let found = rows.filter { $0.id == id }
            precondition(found.count == 1)
            return found[0]
        }
        precondition(rows.count == 4)
        precondition(!only(newerDesktop).cli && only(newerDesktop).updated == late)
        precondition(only(newerCLI).cli && only(newerCLI).updated == late)
        precondition(only(tie).cli)
        precondition(!only(similar).cli)
        precondition(!rows.contains { $0.id == mirrored })
        let fallback = root.appendingPathComponent("fallback")
        let single = try Fixture.index(fallback, "antigravity")
        single.add(mirrored, late, source: "SOURCE_CLI")
        for _ in 0..<3 { single.add(UUID().uuidString, now.addingTimeInterval(-90000)) }
        let recovered = readAgy(now: now, base: fallback)
        precondition(recovered.count == 4 && recovered.contains { $0.id == mirrored && $0.cli })
        print("Deduplication / source filter OK")
    }

    static func indexFailure(_ root: URL, _ now: Date) throws {
        let absent = scanAgy(now: now, base: root)
        precondition(absent.rows.isEmpty && absent.failed.isEmpty)

        let store = try Fixture.index(root, "antigravity")
        let empty = scanAgy(now: now, base: root)
        precondition(empty.rows.isEmpty && empty.failed.isEmpty)

        let run = UUID().uuidString
        let wait = UUID().uuidString
        store.add(run, now.addingTimeInterval(-2))
        store.add(wait, now.addingTimeInterval(-3), waiting: 1)
        let good = scanAgy(now: now, base: root)
        precondition(good.rows.map(\.id) == [run, wait] && good.failed.isEmpty)

        store.lock("conversation_summaries")
        let locked = scanAgy(now: now, base: root)
        precondition(locked.failed == ["antigravity"])
        precondition(locked.rows.map(\.id) == [run, wait])
        precondition(locked.rows.map(\.phase) == [.running, .waiting])
        precondition(locked.rows.allSatisfy { $0.note.hasPrefix("Refresh failed") && $0.tokens == nil })
        // A kept row must not look active forever, and its note must not accumulate.
        let later = scanAgy(now: now.addingTimeInterval(400), base: root)
        precondition(later.rows.map(\.phase) == [.unknown, .waiting])
        precondition(later.rows[0].note == "Refresh failed")

        store.sql("ROLLBACK")
        let recovered = scanAgy(now: now, base: root)
        precondition(recovered.rows == good.rows && recovered.failed.isEmpty)

        store.sql("DELETE FROM conversation_summaries")
        let cleared = scanAgy(now: now, base: root)
        precondition(cleared.rows.isEmpty && cleared.failed.isEmpty)

        // A failure with nothing cached still differs from an empty store.
        let broken = root.appendingPathComponent("antigravity-cli")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 4096).write(to: broken.appendingPathComponent("conversation_summaries.db"))
        let corrupt = scanAgy(now: now, base: root)
        precondition(corrupt.rows.isEmpty && corrupt.failed == ["antigravity-cli"])
        print("Absent / empty / locked / recovered / corrupt index OK")
    }

    static func stepFailure(_ root: URL, _ now: Date) throws {
        let id = UUID().uuidString
        let store = try Fixture.index(root, "antigravity")
        store.add(id, now.addingTimeInterval(-2), status: "IDLE")
        let steps = try Fixture.steps(root, "antigravity", id)
        steps.step(1, blob(now.addingTimeInterval(-10), 42), kind: 15, status: 3)
        let good = readAgy(now: now, base: root)
        precondition(
            good.count == 1 && good[0].phase == .done && good[0].tokens == 42 && good[0].intervals.count == 1)

        steps.lock("steps")
        let locked = scanAgy(now: now, base: root)
        precondition(locked.failed.isEmpty && locked.rows.count == 1)
        precondition(locked.rows[0].phase == .done && locked.rows[0].intervals == good[0].intervals)
        precondition(locked.rows[0].tokens == nil && locked.rows[0].note == "Step refresh failed")

        steps.sql("ROLLBACK")
        precondition(readAgy(now: now, base: root) == good)
        let later = now.addingTimeInterval(55)
        let aged = readAgy(now: later, base: root)
        precondition(aged.first?.tokens == nil && aged.first?.intervals.count == 1)
        steps.sql("PRAGMA journal_mode=WAL")
        steps.step(2, blob(now.addingTimeInterval(-3), 7))
        precondition(readAgy(now: later, base: root).first?.tokens == 7)
        steps.step(3, blob(now.addingTimeInterval(-2), 5))
        precondition(readAgy(now: later, base: root).first?.tokens == 12)
        print("Locked steps / recovery / expiry / WAL updates OK")
    }
}
