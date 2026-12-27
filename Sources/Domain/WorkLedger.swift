import Foundation
import SQLite3

// Shared with Token Ledger. Each connection belongs to a single background operation.
struct WorkRow: Codable, Equatable {
    let id: String
    var parent: String?
    let title: String
    let project: String
    let summary: String
    let model: String
    let start: Date
    let end: Date
    let status: String
}

struct Charge: Codable, Equatable {
    let id: String
    let day: String
    let model: String
    var amount: Double
    var estimated: Bool

    static func money(_ amount: Double) -> String {
        guard amount.isFinite && amount >= 0 else { return "—" }
        if amount > 0 && amount < 0.01 { return "<$0.01" }
        if amount > 0 && amount < 1 {
            let cents = (amount * 100).rounded(.toNearestOrAwayFromZero)
            return String(format: "$%.2f", cents / 100)
        }
        return String(format: "$%.0f", amount.rounded(.toNearestOrAwayFromZero))
    }
}

struct WorkHistory: Equatable {
    var rows = [String: WorkRow]()
    var charges = [Charge]()
    var hourly: Double?
    var updated: Date?
    var forecasts = [String: Date]()
    var overrides = [String: String]()
    func project(_ id: String) -> String {
        let key = root(id)
        if let custom = overrides[key] { return custom }
        if let project = rows[key]?.project, project != "Unassigned" { return project }
        // Generic launch directories carry no identity. Require a majority of
        // named immediate workers before suggesting a project for their parent.
        let candidates = rows.values.filter { $0.parent == key && $0.project != "Unassigned" }.map(\.project)
        let votes = Dictionary(grouping: candidates, by: { $0.lowercased() })
        if let winner = votes.values.max(by: { $0.count < $1.count }), winner.count >= 2,
            winner.count * 2 > candidates.count
        {
            return winner.sorted()[0]
        }
        return "Unassigned"
    }

    func descendants(_ root: String) -> Set<String> {
        let children = Dictionary(grouping: rows.values, by: { $0.parent ?? "" })
        var todo = [root]
        var seen = Set<String>()
        while let id = todo.popLast() {
            if seen.insert(id).inserted { todo += (children[id] ?? []).map(\.id) }
        }
        return seen
    }
    func root(_ id: String) -> String {
        var current = id
        var seen = [String: Int]()
        var path = [String]()
        while let next = rows[current]?.parent, rows[next] != nil {
            if let i = seen[current] { return path[i...].min() ?? id }
            seen[current] = path.count
            path.append(current)
            current = next
        }
        return current
    }
}

final class WorkLedger {
    enum Failure: Error { case database }
    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Application Support/AgentLedger")
    }
    private var db: OpaquePointer?
    init(folder: URL = WorkLedger.folder) throws {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard
            sqlite3_open_v2(
                folder.appendingPathComponent("work-v1.sqlite").path, &db,
                SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK
        else { throw Failure.database }
        sqlite3_busy_timeout(db, 1000)
        try run("PRAGMA journal_mode=WAL")
        try run("CREATE TABLE IF NOT EXISTS tasks(id TEXT PRIMARY KEY, body TEXT NOT NULL)")
        try run(
            "CREATE TABLE IF NOT EXISTS snapshots(day TEXT NOT NULL,id TEXT NOT NULL,body TEXT NOT NULL,PRIMARY KEY(day,id))"
        )
        try run("CREATE TABLE IF NOT EXISTS accounts(id TEXT PRIMARY KEY, body TEXT NOT NULL)")
    }
    deinit { sqlite3_close(db) }
    func run(_ sql: String, _ args: [String] = [], read: ((String) -> Void)? = nil) throws {
        var q: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &q, nil) == SQLITE_OK else { throw Failure.database }
        defer { sqlite3_finalize(q) }
        for (i, arg) in args.enumerated() {
            guard
                sqlite3_bind_text(q, Int32(i + 1), arg, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                    == SQLITE_OK
            else { throw Failure.database }
        }
        while true {
            switch sqlite3_step(q) {
            case SQLITE_DONE: return
            case SQLITE_ROW: if let text = sqlite3_column_text(q, 0) { read?(String(cString: text)) }
            default: throw Failure.database
            }
        }
    }
    func transaction(_ body: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try body()
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }
    func save(_ rows: [WorkRow]) throws {
        guard !rows.isEmpty else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try transaction {
            for row in rows {
                let body = String(decoding: try encoder.encode(row), as: UTF8.self)
                try run(
                    "INSERT INTO tasks VALUES(?,?) ON CONFLICT(id) DO UPDATE SET body=excluded.body WHERE body<>excluded.body",
                    [row.id, body])
                let day = Self.day(row.end)
                try run(
                    "INSERT INTO snapshots VALUES(?,?,?) ON CONFLICT(day,id) DO UPDATE SET body=excluded.body WHERE body<>excluded.body",
                    [day, row.id, body])
            }
        }
    }
    static func day(_ date: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    func versions(_ day: String) throws -> [String: WorkRow] {
        var result = [String: WorkRow]()
        let decoder = JSONDecoder()
        try run("SELECT body FROM snapshots WHERE day=?", [day]) { text in
            if let row = try? decoder.decode(WorkRow.self, from: Data(text.utf8)) { result[row.id] = row }
        }
        return result
    }
    func get<T: Decodable>(_ key: String, as type: T.Type) throws -> T? {
        var value: String?
        try run("SELECT body FROM accounts WHERE id=?", [key]) { value = $0 }
        guard let value else { return nil }
        return try JSONDecoder().decode(T.self, from: Data(value.utf8))
    }
    func put<T: Encodable>(_ key: String, _ value: T) throws {
        try run(
            "INSERT OR REPLACE INTO accounts VALUES(?,?)",
            [key, String(decoding: try JSONEncoder().encode(value), as: UTF8.self)])
    }
    func setProject(_ project: String, for id: String) throws {
        try transaction {
            var map = try get("projects", as: [String: String].self) ?? [:]
            let name = String(project.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64))
            map[id] = name.isEmpty ? nil : name
            try put("projects", map)
        }
    }
    func load(now: Date = Date()) throws -> WorkHistory {
        var history = WorkHistory()
        let decoder = JSONDecoder()
        history.overrides = try get("projects", as: [String: String].self) ?? [:]
        try run("SELECT body FROM tasks") { text in
            if let row = try? decoder.decode(WorkRow.self, from: Data(text.utf8)) { history.rows[row.id] = row }
        }
        if let state = try get("prices", as: AccountState.self) {
            history.charges = state.charges
            history.updated = state.date
            if now.timeIntervalSince(state.date) < 180 {
                history.hourly = state.hourly
            }
        }
        let limits = try get("limits", as: [String: [LimitPoint]].self) ?? [:]
        for (key, series) in limits { history.forecasts[key] = LimitPoint.forecast(series, now: now) }
        return history
    }
}

struct AccountState: Codable {
    let date: Date
    var charges: [Charge]
    var hourly: Double?
    var samples: [SpendPoint]
}
struct SpendPoint: Codable {
    let date: Date
    let total: Double
}
struct LimitPoint: Codable {
    let date: Date
    let used: Double
    let reset: Date
    static func forecast(_ series: [Self], now: Date) -> Date? {
        guard let last = series.last, let first = series.first, last.date <= now,
            now.timeIntervalSince(last.date) < 180,
            last.used < 100, last.used > first.used, last.reset > now,
            last.date.timeIntervalSince(first.date) >= 300,
            series.count >= 4, series.allSatisfy({ abs($0.reset.timeIntervalSince(last.reset)) < 60 }),
            zip(series, series.dropFirst()).allSatisfy({
                $0.used <= $1.used && $1.date.timeIntervalSince($0.date) < 240
            })
        else { return nil }
        let predicted = last.date.addingTimeInterval(
            (100 - last.used) * last.date.timeIntervalSince(first.date) / (last.used - first.used))
        return predicted > now && predicted < last.reset ? predicted : nil
    }
}
