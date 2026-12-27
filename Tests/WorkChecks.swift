import Foundation

@MainActor enum WorkChecks {
    static func run() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let one = try WorkLedger(folder: root)
        let two = try WorkLedger(folder: root)
        precondition(Charge.money(2.5) == "$3" && Charge.money(0.125) == "$0.13")
        precondition(Charge.money(12.49) == "$12" && Charge.money(0.001) == "<$0.01")
        let now = Date()
        let nodes = ["Codex1", "Claude Code2", "Antigravity3"]
        let rows = nodes.enumerated().map { i, id in
            WorkRow(
                id: id, parent: i > 0 ? nodes[i - 1] : nil, title: "Query's test", project: "Demo", summary: "",
                model: "test", start: now, end: now, status: "done")
        }
        try one.save(rows + rows)
        let archived = try two.versions(WorkLedger.day(now))
        precondition(archived.count == 3 && archived[nodes[2]]?.parent == nodes[1])
        var h = try two.load()
        precondition(h.rows.count == 3 && h.descendants(nodes[0]) == Set(nodes))
        precondition(h.root(nodes[2]) == nodes[0])
        try two.setProject(" Orchard ", for: nodes[0])
        h = try one.load()
        precondition(h.project(nodes[2]) == "Orchard")
        try one.setProject("", for: nodes[0])
        h = try two.load()
        precondition(h.project(nodes[2]) == "Demo")
        h.rows[nodes[0]]?.parent = nodes[1]
        precondition(h.descendants(nodes[0]).count == 3 && h.root(nodes[0]) == h.root(nodes[2]))
        let parts = nodes.prefix(2).map {
            Charge(id: $0, day: "2026-03-01", model: "test", amount: 1.25, estimated: false)
        }
        let state = AccountState(date: now, charges: parts, hourly: 2, samples: [])
        try two.put("prices", state)
        let fresh = try one.load(now: now)
        let stale = try one.load(now: now.addingTimeInterval(181))
        precondition(fresh.hourly == 2 && stale.hourly == nil)
        let model = Monitor()
        model.work = fresh
        precondition(model.dollars(nodes[0], team: true) == "≥$3")
        precondition(model.dollars(nodes[2]) == "—")
        let reset = now.addingTimeInterval(7200)
        var series = (0...5).map { i in
            LimitPoint(date: now.addingTimeInterval(Double(i - 5) * 60), used: Double(85 + i), reset: reset)
        }
        precondition(LimitPoint.forecast(series, now: now) == now.addingTimeInterval(600))
        series[0] = LimitPoint(date: series[0].date, used: 95, reset: reset.addingTimeInterval(-3600))
        precondition(LimitPoint.forecast(series, now: now) == nil)
        print("Work ledger persistence, project overrides, team deduplication, stale rate and quota reset OK")
    }
}
