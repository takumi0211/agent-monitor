import Foundation

extension Monitor {
    // The cached summary, only while it still describes the task's current title and request.
    func validBrief(_ row: Session) -> Brief? {
        guard let brief = briefs[row.uid], Luna.matches(brief, row) else { return nil }
        return brief
    }

    // Tasks can finish, change or disappear between attempts, so this runs on every scan.
    private func refreshSummaryFailed() {
        let remains =
            enabled
            && Luna.retryRemains(
                rows, briefs: briefs, goals: goals, retry: lunaRetry, launched: launched, includeAll: includeAll)
        if summaryFailed != remains { summaryFailed = remains }
    }

    func summarizeIfNeeded() {
        refreshSummaryFailed()
        guard enabled, !summarizing, !CommandLine.arguments.contains("--capture") else { return }
        let now = Date()
        let pending = Luna.batch(
            rows, briefs: briefs, goals: goals, attempts: attempts, retry: lunaRetry, launched: launched,
            includeAll: includeAll, now: now)
        guard !pending.isEmpty else { return }
        // Avoid making a short live job wait for a long history response.
        let live = pending.filter { $0.phase == .running || $0.attention }
        let batch = live.isEmpty ? pending : live
        // Attempts older than the longest delay no longer hold anything back.
        attempts = attempts.filter { now.timeIntervalSince($0.value) < Luna.Retry.longestDelay }
        for row in batch { attempts[Luna.attemptKey(row, includeAll: includeAll)] = now }
        summarizing = true
        DispatchQueue.global(qos: .utility).async {
            let summaries = Luna.summarize(batch)
            DispatchQueue.main.async {
                let finished = Date()
                self.summarizing = false
                self.lunaRetry.record(batch, summaries, now: finished)
                let listed = Set(self.rows.map(\.uid))
                self.lunaRetry.retainListed(listed)
                defer { self.refreshSummaryFailed() }
                guard self.enabled else { return }
                let fresh = Luna.usable(summaries, rows: self.rows, goals: self.goals, includeAll: self.includeAll)
                guard !fresh.isEmpty else { return }
                // Listed tasks keep their summary past a day; dropping it would only buy the same one again.
                self.briefs = self.briefs.merging(fresh) { _, new in new }
                    .filter { listed.contains($0.key) || finished.timeIntervalSince($0.value.date) < 86400 }
                self.persistBriefs()
            }
        }
    }
}
