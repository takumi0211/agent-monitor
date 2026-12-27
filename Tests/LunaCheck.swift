import Foundation
@main struct LunaCheck {
    static let base = Date(timeIntervalSince1970:1_800_000_000)

    static func row(_ request: String, _ phase: Phase = .running, updated: TimeInterval = 0, id: String = "one") -> Session {
        Session(id:id,provider:.claude,title:"Agent",phase:phase,updated:base.addingTimeInterval(updated),request:request)
    }
    static func brief(_ row: Session) -> Brief {
        Brief(name:"A",goal:"Goal A",date:base,stamp:row.updated,input:Luna.fingerprint(row))
    }

    static func inputs() throws {
        let launched = base.addingTimeInterval(-60)
        let later = base.addingTimeInterval(900)
        let a = row("Request A"), saved = brief(a)
        precondition(Luna.wants(a,prior:nil,launched:launched,now:later))

        // Log growth alone neither hides nor renews a summary.
        let touched = row("Request A",updated:890)
        precondition(Luna.matches(saved,touched))
        precondition(!Luna.wants(touched,prior:saved,launched:launched,now:later))

        // A new request hides it at once and renews it after the minimum interval.
        let b = row("Request B",updated:890)
        precondition(!Luna.matches(saved,b))
        precondition(!Luna.wants(b,prior:saved,launched:launched,now:base.addingTimeInterval(299)))
        precondition(Luna.wants(b,prior:saved,launched:launched,now:later))

        // Work that finished before launch is not summarized.
        precondition(!Luna.wants(row("Request B",.done,updated:-90),prior:nil,launched:launched,now:later))

        // A turn whose request is not logged yet waits briefly.
        var opening = row("")
        opening.started = base
        precondition(!Luna.wants(opening,prior:nil,launched:launched,now:base.addingTimeInterval(5)))
        precondition(Luna.wants(opening,prior:nil,launched:launched,now:base.addingTimeInterval(15)))

        // Caches without a hash still decode and hold only until the log changes.
        let old = try JSONDecoder().decode([String:Brief].self,from:Data(#"{"x":{"name":"A","goal":"G","date":0,"stamp":100}}"#.utf8))["x"]!
        precondition(old.input == nil)
        var same = a
        same.updated = Date(timeIntervalSinceReferenceDate:100)
        precondition(Luna.matches(old,same))
        same.updated = Date(timeIntervalSinceReferenceDate:101)
        precondition(!Luna.matches(old,same))
        let copy = try JSONDecoder().decode(Brief.self,from:JSONEncoder().encode(saved))
        precondition(copy.input == saved.input && Luna.matches(copy,a))
    }

    // Scan every 5 seconds for a day while every call fails.
    static func failingCalls(_ row: Session) -> [TimeInterval] {
        var retry = Luna.Retry(), last: Date?, calls = [TimeInterval]()
        for second in stride(from:0.0,to:86400,by:5) {
            let now = base.addingTimeInterval(second)
            guard retry.allows(row,last:last,now:now) else { continue }
            last = now
            calls.append(second)
            retry.record([row],[:],now:now)
        }
        return calls
    }

    static func retries() {
        let running = failingCalls(row("Request A"))
        let gaps = zip(running.dropFirst(),running).map { $0 - $1 }
        precondition(Array(gaps.prefix(6)) == [300,600,1200,2400,3600,3600])
        precondition(failingCalls(row("Request A",.done)) == [0,300,900])

        // The global delay holds back tasks that have not been tried; success clears it.
        let a = row("Request A"), b = row("Request B",id:"two")
        var retry = Luna.Retry()
        retry.record([a],[:],now:base)
        precondition(!retry.allows(b,last:nil,now:base.addingTimeInterval(299)))
        precondition(retry.allows(b,last:nil,now:base.addingTimeInterval(300)))
        retry.record([b],[b.uid:brief(b)],now:base.addingTimeInterval(300))
        precondition(retry.failures == 0 && retry.allows(b,last:nil,now:base.addingTimeInterval(300)))

        // A task repeatedly missing from replies backs off alone, until its request changes.
        let done = row("Request A",.done)
        for _ in 0..<3 { retry.record([done,b],[b.uid:brief(b)],now:base) }
        precondition(!retry.allows(done,last:nil,now:base.addingTimeInterval(80000)))
        precondition(retry.allows(row("Request C",.done),last:nil,now:base))
    }

    static func main() throws {
        let sample = Luna.clean("https://example.org hello@example.org /Users/name/documents api_key=example")
        precondition(!sample.contains("example") && !sample.contains("/Users/"))
        var draft = TaskDraft(row:row("A"),name:"Initial",goal:"Reported")
        draft.name = "Renamed"
        precondition(draft.nameChanged && !draft.goalChanged)
        draft.name = "Initial"
        draft.goal = "New"
        precondition(!draft.nameChanged && draft.goalChanged)
        try inputs()
        retries()
        print("Luna offline OK")
        // The rest calls the real CLI and uses quota.
        guard CommandLine.arguments.contains("--live") else { return }
        let rows = ["ゴールの表示を追加して親子の役割を区別する","入力待ちとツール応答待ちを区別する"].map { Session(id:UUID().uuidString,provider:.claude,title:"Agent",phase:.running,updated:Date(),request:$0) }
        let values = Luna.summarize(rows)
        precondition(values.count == 2)
        print("Luna OK")
    }
}
