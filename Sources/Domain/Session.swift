import Foundation

enum Provider: String, CaseIterable, Hashable {
    case claude = "Claude Code"
    case codex = "Codex"
    case agy = "Antigravity"
}

enum Phase: String, Hashable {
    case running, waiting, approval, done, failed, unknown, idle
}

struct Session: Identifiable, Hashable {
    let id: String
    let provider: Provider
    var title: String
    var phase: Phase
    var started: Date?
    var updated: Date
    var tokens: Int? = nil
    var totals = TokenTotals()
    var intervals: [DateInterval] = []
    var pid: Int32? = nil
    var cwd: String? = nil
    var note: String = ""
    var cli: Bool = false
    var parent: String? = nil
    var tool: String? = nil
    var goal: String? = nil
    var recentTools: [String] = []
    var request = ""
    // Native routing metadata is independent of editable report links.
    var nativeParent: String?
    var rolloutPath: String?
    var model: String?
    var indexPending = false
    // The original app's label, separate from any report or generated fallback.
    var threadTitle: String?
    var codexLauncher: String?
    var sourceTitle: String? {
        guard parent == nil, let threadTitle, !threadTitle.isEmpty else { return nil }
        return threadTitle
    }
    var displayModel: String {
        guard let model else { return sourceLabel }
        if model.hasPrefix("gemini-4-neon") { return "Neon" }
        if model.hasPrefix("claude-opus-") {
            return "Opus " + model.dropFirst(12).replacingOccurrences(of: "-", with: ".")
        }
        if model == "fable" { return "Fable" }
        if model.hasPrefix("gpt-") { return "GPT-" + model.dropFirst(4) }
        return model
    }
    var sourceLabel: String {
        provider == .agy ? (cli ? "Antigravity CLI" : "Antigravity Desktop") : provider.rawValue
    }
}

extension Session {
    var uid: String { provider.rawValue + id }
    var attention: Bool { phase.needsAttention }

    var duration: String { duration(at: Date()) }

    func duration(at now: Date) -> String {
        guard let started else { return "—" }
        let end = phase == .running || attention ? now : updated
        let seconds = Int(max(0, end.timeIntervalSince(started)))
        if seconds >= 3600 {
            return String(format: "%dh %02dm", seconds / 3600, seconds / 60 % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

extension Phase {
    var needsAttention: Bool { self == .approval || self == .waiting }
    var label: String { rawValue.capitalized }
    var rank: Int {
        switch self {
        case .approval: return 0
        case .waiting: return 1
        case .running: return 2
        case .failed: return 3
        case .done: return 4
        case .idle: return 5
        case .unknown: return 6
        }
    }
}

/// All providers report output totals for the trailing minute.
enum OutputRate {
    static func formatted(_ tokens: Int) -> String {
        let rate = Double(tokens) / 60
        let digits = rate > 0 && rate < 1 ? 2 : 1
        return rate.formatted(.number.precision(.fractionLength(digits)))
    }
}

/// Non-overlapping counts. Cache writes are new input, reads are reused input.
struct TokenTotals: Hashable {
    var input: Int?
    var cached: Int?
    var output: Int?
    var partial = false

    static func parsed(_ usage: [String: Any], provider: Provider) -> Self {
        func count(_ key: String) -> Int? {
            guard let value = usage[key] as? Int, (0...1_000_000_000_000).contains(value) else { return nil }
            return value
        }
        var result = Self(output: count("output_tokens"))
        let input = count("input_tokens")
        switch provider {
        case .codex:
            let cached = count("cached_input_tokens")
            if let input, let cached, cached <= input {
                result.input = input - cached
                result.cached = cached
            }
        case .claude:
            result.cached = count("cache_read_input_tokens")
            if let input { result.input = input + (count("cache_creation_input_tokens") ?? 0) }
        case .agy: break
        }
        return result
    }

    func mergingSnapshot(_ other: Self) -> Self {
        func latest(_ a: Int?, _ b: Int?) -> Int? { [a, b].compactMap { $0 }.max() }
        return Self(
            input: latest(input, other.input), cached: latest(cached, other.cached),
            output: latest(output, other.output))
    }

    static func sum<S: Sequence>(_ items: S) -> Self where S.Element == Self {
        var result = Self()
        var first = true
        for item in items {
            if first {
                result = item
                first = false
                continue
            }
            result.partial = result.partial || item.partial
            for key in [\Self.input, \Self.cached, \Self.output] {
                let a = result[keyPath: key]
                let b = item[keyPath: key]
                if (a == nil) != (b == nil) { result.partial = true }
                if a != nil || b != nil { result[keyPath: key] = (a ?? 0) + (b ?? 0) }
            }
        }
        return result
    }
}
