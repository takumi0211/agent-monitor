import Foundation

struct LunaCheck {
    static let base = Date(timeIntervalSince1970: 1_800_000_000)

    static func row(_ request: String, _ phase: Phase = .running, updated: TimeInterval = 0, id: String = "one")
        -> Session
    {
        Session(
            id: id, provider: .claude, title: "Agent", phase: phase, updated: base.addingTimeInterval(updated),
            request: request)
    }
    static func brief(_ row: Session) -> Brief {
        Brief(
            name: "A", goal: "Goal A", date: base, stamp: row.updated, input: Luna.fingerprint(row),
            activity: "Review tests", tools: Luna.toolNames(row))
    }

    static func inputs() throws {
        let launched = base.addingTimeInterval(-60)
        let later = base.addingTimeInterval(900)
        let a = row("Request A")
        let saved = brief(a)
        precondition(Luna.wants(a, prior: nil, launched: launched, now: later))

        // Log growth alone neither hides nor renews a summary.
        let touched = row("Request A", updated: 890)
        precondition(Luna.matches(saved, touched))
        precondition(!Luna.wants(touched, prior: saved, launched: launched, now: later))

        var busy = touched
        busy.recentTools = ["Read", "Edit"]
        precondition(Luna.wants(busy, prior: saved, launched: launched, now: later))
        precondition(!Luna.wants(busy, prior: saved, launched: launched, now: base.addingTimeInterval(299)))

        // A new request hides it at once and renews it after the minimum interval.
        let b = row("Request B", updated: 890)
        precondition(!Luna.matches(saved, b))
        precondition(!Luna.wants(b, prior: saved, launched: launched, now: base.addingTimeInterval(299)))
        precondition(Luna.wants(b, prior: saved, launched: launched, now: later))

        let recent = base.addingTimeInterval(20)
        let attempts = [Luna.attemptKey(a, includeAll: true): base]
        func due(_ item: Session) -> Bool {
            !Luna.batch(
                [item], briefs: [a.uid: saved], goals: [:], attempts: attempts,
                retry: Luna.Retry(), launched: launched, includeAll: true, now: recent
            ).isEmpty
        }
        precondition(due(b) && !due(a) && !due(busy))

        // A changed secret alone never renews a summary; a visible change does.
        let first = row("Fix login\npassword: alpha")
        let rotated = row("Fix login\npassword: bravo")
        let changed = row("Fix logout\npassword: alpha")
        precondition(Luna.matches(brief(first), rotated))
        precondition(!Luna.wants(rotated, prior: brief(first), launched: launched, now: later))
        precondition(Luna.wants(changed, prior: brief(first), launched: launched, now: later))

        // Fully hidden requests cannot be told apart, so they neither reuse nor request a summary.
        let secret = row("password: alpha")
        let other = row("password: bravo")
        precondition(!Luna.matches(brief(secret), other) && !Luna.matches(brief(secret), secret))
        precondition(!Luna.wants(secret, prior: nil, launched: launched, now: later))
        precondition(!Luna.wants(secret, prior: saved, launched: launched, now: later))
        // A visible title does not stand in for a hidden request, but a title alone is enough.
        var titled = row("")
        precondition(Luna.wants(titled, prior: nil, launched: launched, now: later))
        titled.title = "token: alpha"
        precondition(!Luna.wants(titled, prior: nil, launched: launched, now: later))

        // Work that finished before launch is not summarized.
        precondition(!Luna.wants(row("Request B", .done, updated: -90), prior: nil, launched: launched, now: later))

        // A turn whose request is not logged yet waits briefly.
        var opening = row("")
        opening.started = base
        precondition(!Luna.wants(opening, prior: nil, launched: launched, now: base.addingTimeInterval(5)))
        precondition(Luna.wants(opening, prior: nil, launched: launched, now: base.addingTimeInterval(15)))

        // Caches without a hash still decode and hold only until the log changes.
        let old = try JSONDecoder().decode(
            [String: Brief].self, from: Data(#"{"x":{"name":"A","goal":"G","date":0,"stamp":100}}"#.utf8))["x"]!
        precondition(old.input == nil)
        var same = a
        same.updated = Date(timeIntervalSinceReferenceDate: 100)
        precondition(Luna.matches(old, same))
        same.updated = Date(timeIntervalSinceReferenceDate: 101)
        precondition(!Luna.matches(old, same))
        let copy = try JSONDecoder().decode(Brief.self, from: JSONEncoder().encode(saved))
        precondition(copy.input == saved.input && Luna.matches(copy, a))
    }

    // Scan every 5 seconds for a day while every call fails.
    static func failingCalls(_ row: Session) -> [TimeInterval] {
        var retry = Luna.Retry()
        var last: Date?
        var calls = [TimeInterval]()
        for second in stride(from: 0.0, to: 86400, by: 5) {
            let now = base.addingTimeInterval(second)
            guard retry.allows(row, last: last, now: now) else { continue }
            last = now
            calls.append(second)
            retry.record([row], [:], now: now)
        }
        return calls
    }

    static func retries() {
        let running = failingCalls(row("Request A"))
        let gaps = zip(running.dropFirst(), running).map { $0 - $1 }
        precondition(Array(gaps.prefix(6)) == [300, 600, 1200, 2400, 3600, 3600])
        precondition(failingCalls(row("Request A", .done)) == [0, 300, 900])

        // The global delay holds back tasks that have not been tried; success clears it.
        let a = row("Request A")
        let b = row("Request B", id: "two")
        var retry = Luna.Retry()
        retry.record([a], [:], now: base)
        precondition(!retry.allows(b, last: nil, now: base.addingTimeInterval(299)))
        precondition(retry.allows(b, last: nil, now: base.addingTimeInterval(300)))
        retry.record([b], [b.uid: brief(b)], now: base.addingTimeInterval(300))
        precondition(retry.failures == 0 && retry.allows(b, last: nil, now: base.addingTimeInterval(300)))

        // A task repeatedly missing from replies backs off alone, until its request changes.
        let done = row("Request A", .done)
        for _ in 0..<3 { retry.record([done, b], [b.uid: brief(b)], now: base) }
        precondition(!retry.allows(done, last: nil, now: base.addingTimeInterval(80000)))
        precondition(retry.allows(row("Request C", .done), last: nil, now: base))
    }

    static func pendingRetries() {
        let launched = base.addingTimeInterval(-60)
        let running = row("Request A")
        let done = row("Request A", .done)
        var retry = Luna.Retry()
        func remains(_ row: Session, _ briefs: [String: Brief] = [:], _ goals: [String: String] = [:]) -> Bool {
            Luna.retryRemains([row], briefs: briefs, goals: goals, retry: retry, launched: launched)
        }
        precondition(!remains(running))
        retry.record([done], [:], now: base)
        retry.record([done], [:], now: base)
        precondition(remains(done))
        retry.record([done], [:], now: base)
        precondition(!remains(done) && !retry.allows(done, last: nil, now: base.addingTimeInterval(80000)))

        // Active work continues to retry, unless the summary is no longer needed.
        precondition(remains(running))
        precondition(!remains(running, [:], [running.uid: "Manual"]))
        precondition(!remains(running, [running.uid: brief(running)]))
        var reported = running
        reported.goal = "Reported"
        precondition(!remains(reported))
        precondition(!remains(row("Request B")))
        // Even a recorded failure leaves no retry for a fully hidden request.
        let secret = row("password: alpha")
        retry.record([secret], [:], now: base)
        precondition(retry.pending(secret) && !remains(secret))
        precondition(!Luna.retryRemains([], briefs: [:], goals: [:], retry: retry, launched: launched))

        // A partial reply leaves a retry only for the missing task.
        let other = row("Request B", id: "two")
        var partial = Luna.Retry()
        partial.record([running, other], [other.uid: brief(other)], now: base)
        precondition(partial.pending(running) && !partial.pending(other))
        partial.record([running], [running.uid: brief(running)], now: base)
        precondition(!partial.pending(running))
    }

    static func batches() {
        let launched = base.addingTimeInterval(-60)
        let rows = (0..<25).map { row("Request \($0)", id: "\($0)") }
        var retry = Luna.Retry()
        var attempts = [String: Date]()
        var briefs = [String: Brief]()
        func ids(_ later: TimeInterval, _ goals: [String: String] = [:]) -> [String] {
            Luna.batch(
                rows, briefs: briefs, goals: goals, attempts: attempts, retry: retry, launched: launched,
                now: base.addingTimeInterval(later)
            ).map(\.id)
        }
        // At most 20 tasks go out at once, in list order, without those that have a goal.
        precondition(ids(0) == (0..<20).map(String.init))
        precondition(ids(0, [rows[0].uid: "Manual"]) == (1..<21).map(String.init))

        // The first task is missing from the reply; the rest follow at once and it returns later.
        for row in rows.prefix(20) { attempts[row.uid] = base }
        for row in rows[1..<20] { briefs[row.uid] = brief(row) }
        retry.record(Array(rows.prefix(20)), briefs, now: base)
        precondition(ids(5) == (20..<25).map(String.init))
        precondition(ids(300) == ["0"] + (20..<25).map(String.init))

        // An entirely failed call holds back every task.
        retry.record(Array(rows[20...]), [:], now: base)
        precondition(ids(299).isEmpty && ids(300).count == 6)
    }

    // Replies arrive up to 80 seconds late, when the list may have moved on.
    static func lateReplies() {
        let a = row("Request A")
        let b = row("Request B", id: "two")
        let replies = [a.uid: brief(a), b.uid: brief(b)]
        func kept(_ rows: [Session], _ goals: [String: String] = [:]) -> Set<String> {
            Set(Luna.usable(replies, rows: rows, goals: goals).keys)
        }
        precondition(kept([a, b]) == [a.uid, b.uid])
        precondition(kept([b]) == [b.uid])
        precondition(kept([a, b], [a.uid: "Manual"]) == [b.uid])
        var reported = a
        reported.goal = "Reported"
        precondition(kept([reported, b]) == [b.uid])
        precondition(kept([row("Request C"), b]) == [b.uid])
    }

    static func privacy() {
        // Every sample hides these words.
        let hidden = ["alpha", "bravo", "charlie", "short-test-123"]
        let samples = [
            #"Authorization: Bearer short-test-123"#,
            #"curl -H "Authorization: Basic alpha""#,
            #"use Bearer short-test-123"#,
            #"{"password":"alpha"}"#,
            #"{"password" : "alpha \"bravo\" charlie"}"#,
            #"{\"password\":\"alpha \\\"bravo\\\" charlie\"}"#,
            #"{"password":"alpha bravo"#,
            #"{"url":"https://host","password":"alpha bravo"}"#,
            #"{"tokens":["alpha bravo","charlie"]}"#,
            #"password: alpha bravo charlie"#,
            #"password = 'alpha bravo' token="charlie bravo""#,
            #"password='alpha'\''bravo charlie'"#,
            #"The password for staging is alpha bravo"#,
            #"The password is: alpha bravo"#,
            #"Password for the staging server: alpha bravo"#,
            #"**Password**: alpha bravo"#,
            #"env["DB_PASSWORD"] = "alpha bravo""#,
            #"AWS_SECRET_ACCESS_KEY=alpha"#,
            #"API key: alpha bravo"#,
            #"secret key: alpha"#,
            #"accessToken: alpha"#,
            #"login --password alpha"#,
            #"login --api-key "alpha bravo""#,
            #"["--token","alpha bravo"]"#,
            #"curl -u alpha:bravo"#,
            #"passphrase "alpha bravo""#,
            #"<password>alpha bravo</password>"#,
            #"パスワード：alpha bravo"#,
            #"パスワードは alpha bravo です"#,
            #"パスワードを alpha に変更"#,
            #"Change the password to alpha bravo"#,
            #"Change the staging password to alpha"#,
            #"Set root password to alpha"#,
            #"Update the password to alpha bravo"#,
            #"Rotate the API key to alpha"#,
            #"Change `password` to alpha bravo"#,
            #"Change the password for staging to alpha"#,
            #"The password on staging is alpha"#,
            #"postgres://alpha:bravo@charlie/db"#,
            #"sk-alpha ghp_bravo"#,
            #"open "/Users/alpha/bravo charlie/file""#,
            #"open ~/alpha\ bravo/charlie"#,
            #"mail alpha@bravo.test"#,
            "password:\nalpha",
            "password: |\n  alpha\n  bravo",
            "pass\u{200B}word: alpha",
            "-----BEGIN PRIVATE KEY-----\nalpha\nbravo\n-----END PRIVATE KEY-----",
            "-----BEGIN PRIVATE KEY-----\nalpha\nbravo",
        ]
        for sample in samples {
            let text = Luna.clean(sample)
            precondition(!hidden.contains { text.contains($0) }, "Leaked: \(sample) -> \(text)")
            precondition(text.contains("[…]"), "Unmarked: \(sample)")
        }

        // Text around a delimited secret, and ordinary titles, survive.
        precondition(Luna.clean(#"{"password":"a \"b\" c","task":"Fix login"}"#).contains("Fix login"))
        precondition(Luna.clean("password: alpha\nFix login").hasSuffix("Fix login"))
        for plain in ["Tokenizer crash: fix parser", "Compass: rotate icon", "ゴールの表示を追加する"] {
            precondition(Luna.clean(plain) == plain)
        }

        // Limits never leave part of a token or marker behind.
        let words = String(repeating: "a ", count: 158)
        precondition(Luna.clean(words + "abcdefghij") == words.dropLast())
        precondition(Luna.clean(words + "ab https://example.org").hasSuffix("ab"))
        precondition(Luna.clean(String(repeating: "あ", count: 400)).count == 320)
        precondition(Luna.clean(String(repeating: "x.", count: 1500)) == "[…]")

        // The payload masks every field, including a token already cut by the log reader.
        let head = "https://" + String(repeating: "a", count: 200) + " Fix login "
        let tail = "zyxwvut987"
        var item = row(head + String(repeating: "あ", count: 400 - head.count - tail.count) + tail)
        item.title = "token: alpha"
        item.recentTools = ["Read", "password=bravo"]
        precondition(item.request.count == 400)
        let sent = Luna.payload([item])[0]
        let all = sent.values.joined(separator: "\n")
        precondition(!hidden.contains { all.contains($0) } && !all.contains(tail))
        precondition(sent["request"]!.contains("Fix login") && sent["tools"] == "Read,[…]" && sent["index"] == "0")
    }

    static func run() throws {
        privacy()
        pendingRetries()
        batches()
        lateReplies()
        let sample = Luna.clean("https://example.org hello@example.org /Users/name/documents api_key=example")
        precondition(!sample.contains("example") && !sample.contains("/Users/"))
        var draft = TaskDraft(row: row("A"), name: "Initial", goal: "Reported")
        draft.name = "Renamed"
        precondition(draft.nameChanged && !draft.goalChanged)
        draft.name = "Initial"
        draft.goal = "New"
        precondition(!draft.nameChanged && draft.goalChanged)
        precondition(TokenStrip.compact(264000) == "264k")
        precondition(TokenStrip.compact(1_010_000) == "1.01M")
        precondition(TokenStrip.compact(1_360_000_000) == "1.36B")
        let receipts = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: receipts) }
        let events = """
            {"type":"thread.started","thread_id":"00000000-0000-0000-0000-000000000001"}
            {"type":"item.completed","text":"PRIVATE_TASK"}
            {"type":"turn.completed","usage":{"input_tokens":500,"cached_input_tokens":300,"output_tokens":40,"extra":"PRIVATE_TASK"}}
            """
        for _ in 0..<2 { try LunaUsage.record(Data(events.utf8), at: Date(timeIntervalSince1970: 0), in: receipts) }
        let files = try FileManager.default.contentsOfDirectory(
            at: receipts.appendingPathComponent("1970/01/01"), includingPropertiesForKeys: nil)
        precondition(files.count == 1)
        let receipt = try String(contentsOf: files[0], encoding: .utf8)
        precondition(
            !receipt.contains("PRIVATE_TASK") && receipt.contains("token_count")
                && receipt.contains("cached_input_tokens"))
        try inputs()
        retries()
        print("Luna offline OK")
        // The rest calls the real CLI and uses quota.
        guard CommandLine.arguments.contains("--live") else { return }
        let rows = ["ゴールの表示を追加して親子の役割を区別する", "入力待ちとツール応答待ちを区別する"].map {
            Session(
                id: UUID().uuidString, provider: .claude, title: "Agent", phase: .running, updated: Date(),
                request: $0)
        }
        let values = Luna.summarize(rows)
        precondition(values.count == 2)
        precondition(values.values.allSatisfy { !($0.activity ?? "").isEmpty && !$0.name.isEmpty })
        print("Luna OK")
    }
}
