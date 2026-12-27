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
