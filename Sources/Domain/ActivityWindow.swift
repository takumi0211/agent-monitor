import Foundation

enum ActivityWindow {
    static let span: TimeInterval = 24 * 3600

    typealias Lanes = [Provider: [DateInterval]]

    // Carry only time ranges across scans, even when a CLI process disappears.
    static func lanes(_ rows: [Session], previous: Lanes = [:], endingAt now: Date) -> Lanes {
        var ranges = previous
        for row in rows { ranges[row.provider, default: []].append(contentsOf: row.intervals) }
        return ranges.mapValues { merge($0, endingAt: now) }
    }

    /// Count overlapping work only once, even when multiple tools ran concurrently.
    static func merge(_ intervals: [DateInterval], endingAt now: Date) -> [DateInterval] {
        let window = DateInterval(start: now.addingTimeInterval(-span), end: now)
        let clipped = intervals.compactMap { $0.intersection(with: window) }
            .filter { $0.duration > 0 }
            .sorted { $0.start < $1.start }
        var result: [DateInterval] = []
        for interval in clipped {
            if let last = result.last, interval.start <= last.end {
                result[result.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                result.append(interval)
            }
        }
        return result
    }
}
