import CryptoKit
import Foundation

struct Brief: Codable {
    let name: String
    let goal: String
    let date: Date
    let stamp: Date
    // Hash of the masked title and request. Missing in older caches.
    var input: String? = nil
    var activity: String? = nil
    var tools: String? = nil
    var project: String? = nil
}

enum Luna {
    struct Summary: Decodable {
        let project: String?
        let index: Int
        let activity: String
        let name: String
        let goal: String
    }
    struct Reply: Decodable { let tasks: [Summary] }

    static let interval: TimeInterval = 300

    // Failure state shared by all tasks, plus consecutive misses per task and input.
    struct Retry {
        static let finishedLimit = 3
        static let longestDelay: TimeInterval = 3600
        private(set) var failures = 0
        private(set) var next = Date.distantPast
        private var misses = [String: (input: String, count: Int)]()

        // 5, 10, 20, 40, then at most 60 minutes.
        static func delay(_ count: Int) -> TimeInterval {
            min(longestDelay, Luna.interval * pow(2, Double(min(max(count, 1), 5) - 1)))
        }

        // Misses only count against the input that caused them.
        private func count(_ row: Session) -> Int {
            guard let miss = misses[row.uid], miss.input == Luna.fingerprint(row) else { return 0 }
            return miss.count
        }

        // Active tasks keep retrying at the longest delay; finished ones give up.
        private func exhausted(_ row: Session) -> Bool {
            count(row) >= Self.finishedLimit && row.phase != .running && !row.attention
        }

        func pending(_ row: Session) -> Bool { count(row) > 0 && !exhausted(row) }

        func allows(_ row: Session, last: Date?, now: Date) -> Bool {
            guard now >= next, !exhausted(row) else { return false }
            guard let last else { return true }
            return now.timeIntervalSince(last) >= Self.delay(count(row))
        }

        mutating func retainListed(_ ids: Set<String>) {
            misses = misses.filter { ids.contains($0.key) }
        }

        mutating func record(_ batch: [Session], _ values: [String: Brief], now: Date) {
            for row in batch {
                if values[row.uid] != nil {
                    misses[row.uid] = nil
                    continue
                }
                misses[row.uid] = (Luna.fingerprint(row), count(row) + 1)
            }
            if values.isEmpty {
                failures += 1
                next = now.addingTimeInterval(Self.delay(failures))
            } else {
                failures = 0
                next = .distantPast
            }
        }
    }

    // Views ask for this on every redraw, so avoid repeating the masking.
    // Keys are digests that stay in memory, so the cache holds no original text.
    private static let prints: NSCache<NSData, NSString> = {
        let cache = NSCache<NSData, NSString>()
        cache.countLimit = 256
        return cache
    }()

    // Hashes only masked text, because summaries save the result to disk.
    // Empty when masking hides the whole request: such tasks cannot be told apart or summarized.
    static func fingerprint(_ row: Session) -> String {
        let key = Data(SHA256.hash(data: Data((row.title + "\n" + row.request).utf8))) as NSData
        if let hit = prints.object(forKey: key) { return hit as String }
        let text = masked(row)
        let subject = row.request.isEmpty ? text.title : text.request
        let hidden = subject.contains(mask) && !subject.contains { $0.isLetter || $0.isNumber }
        let value =
            hidden
            ? ""
            : SHA256.hash(data: Data((text.title + "\n" + text.request).utf8))
                .map { String(format: "%02x", $0) }.joined()
        prints.setObject(value as NSString, forKey: key)
        return value
    }

    static func matches(_ brief: Brief, _ row: Session) -> Bool {
        let current = fingerprint(row)
        guard !current.isEmpty else { return false }
        if let input = brief.input { return input == current }
        // Without a hash, only an untouched log proves that the request is the same.
        return row.updated <= brief.stamp
    }

    static func attemptKey(_ row: Session, includeAll: Bool) -> String {
        includeAll ? row.uid + ":" + fingerprint(row) : row.uid
    }

    static func wants(_ row: Session, prior: Brief?, launched: Date, includeAll: Bool = false, now: Date) -> Bool {
        guard !row.indexPending || !row.request.isEmpty, row.phase != .unknown || includeAll,
            !row.request.isEmpty || !row.title.isEmpty,
            includeAll || row.phase == .running || row.attention || row.updated >= launched,
            !fingerprint(row).isEmpty
        else { return false }
        // A new turn is logged just before its request text; do not spend a call on the title alone.
        if row.provider != .agy, row.request.isEmpty, row.phase == .running,
            let started = row.started, now.timeIntervalSince(started) < 15
        {
            return false
        }
        guard let prior else { return true }
        if includeAll && !matches(prior, row) { return true }
        let toolsChanged = row.phase == .running && prior.tools != nil && prior.tools != toolNames(row)
        return (!matches(prior, row) || prior.activity == nil || toolsChanged)
            && now.timeIntervalSince(prior.date) >= interval
    }

    // The default scope skips manual and reported goals.
    private static func hasGoal(_ row: Session, _ goals: [String: String]) -> Bool {
        row.goal != nil || goals[row.uid] != nil
    }

    private static func needsSummary(
        _ row: Session, briefs: [String: Brief], goals: [String: String], launched: Date, includeAll: Bool = false,
        now: Date
    ) -> Bool {
        (includeAll || !hasGoal(row, goals))
            && wants(row, prior: briefs[row.uid], launched: launched, includeAll: includeAll, now: now)
    }

    // A task can disappear, change its request or gain a goal while the CLI is working.
    static func usable(
        _ replies: [String: Brief], rows: [Session], goals: [String: String], includeAll: Bool = false
    ) -> [String: Brief] {
        var result = [String: Brief]()
        for row in rows where includeAll || !hasGoal(row, goals) {
            if let brief = replies[row.uid], matches(brief, row) { result[row.uid] = brief }
        }
        return result
    }

    // The tasks to send now, in list order.
    static func batch(
        _ rows: [Session], briefs: [String: Brief], goals: [String: String], attempts: [String: Date],
        retry: Retry, launched: Date, includeAll: Bool = false, now: Date
    ) -> [Session] {
        guard now >= retry.next else { return [] }
        return Array(
            rows.lazy.filter { row in
                needsSummary(
                    row, briefs: briefs, goals: goals, launched: launched, includeAll: includeAll, now: now)
                    && retry.allows(row, last: attempts[attemptKey(row, includeAll: includeAll)], now: now)
            }.prefix(20))
    }

    // True while a task whose last attempt failed is still due for another one.
    static func retryRemains(
        _ rows: [Session], briefs: [String: Brief], goals: [String: String], retry: Retry, launched: Date,
        includeAll: Bool = false
    ) -> Bool {
        rows.contains { row in
            // The distant date skips the timing checks: a delayed retry still remains.
            retry.pending(row)
                && needsSummary(
                    row, briefs: briefs, goals: goals, launched: launched, includeAll: includeAll,
                    now: .distantFuture)
        }
    }
}
