import Foundation

struct Checks {
    static var failures = 0
    static var total = 0

    static func expect(_ name: String, _ bad: Int) {
        if bad > 0 { failures += 1 }
        print(bad == 0 ? "  ok  " : "  FAIL", name, bad == 0 ? "" : "(\(bad) rows)")
    }

    static func timed(_ read: (Date) -> [Session]) -> (rows: [Session], ms: Double, now: Date) {
        let now = Date()
        let t0: UInt64 = DispatchTime.now().uptimeNanoseconds
        let rows: [Session] = autoreleasepool { read(now) }
        let t1: UInt64 = DispatchTime.now().uptimeNanoseconds
        return (rows, Double(t1 - t0) / 1_000_000, now)
    }

    static func check(_ provider: Provider, _ read: (Date) -> [Session]) {
        let first = timed(read)
        let rows: [Session] = first.rows
        total += rows.count
        let limit: Date = first.now.addingTimeInterval(60)
        print("\(provider.rawValue): \(rows.count) sessions")
        for phase in [Phase.approval, .waiting, .running, .failed, .done, .idle, .unknown] {
            let n: Int = rows.filter { $0.phase == phase }.count
            if n > 0 { print("   ", phase.rawValue, n) }
        }
        if rows.isEmpty { print("  note  no data, row checks are vacuous") }
        let blank = CharacterSet.whitespacesAndNewlines
        expect("provider matches", rows.filter { $0.provider != provider }.count)
        expect("id not empty", rows.filter { $0.id.isEmpty }.count)
        expect("id unique", rows.count - Set(rows.map { $0.id }).count)
        expect("title not empty", rows.filter { $0.title.trimmingCharacters(in: blank).isEmpty }.count)
        expect("updated not in future", rows.filter { $0.updated > limit }.count)
        expect(
            "started before updated",
            rows.filter { ($0.started ?? .distantPast) > $0.updated.addingTimeInterval(1) }.count)
        expect("tokens not negative", rows.filter { ($0.tokens ?? 0) < 0 }.count)
        expect("pid positive", rows.filter { ($0.pid ?? 1) <= 0 }.count)
        expect("intervals not in future", rows.filter { s in s.intervals.contains { $0.end > limit } }.count)
        let warm: [Double] = (0..<5).map { _ in timed(read).ms }.sorted()
        print(
            String(format: "  time  first %.1f ms, repeat median %.1f ms, max %.1f ms", first.ms, warm[2], warm[4]))
        expect("repeat median under 1000 ms", warm[2] < 1000 ? 0 : 1)
    }

    static func main() {
        check(.claude) { readClaude(now: $0) }
        check(.codex) { readCodex(now: $0) }
        check(.agy) { readAgy(now: $0) }
        expect("at least one local session", total == 0 ? 1 : 0)
        print(failures == 0 ? "PASS" : "FAILED \(failures) checks")
        exit(failures == 0 ? 0 : 1)
    }
}
