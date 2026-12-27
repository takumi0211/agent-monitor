import Foundation

enum Provider: String, CaseIterable, Hashable {
    case claude = "Claude Code", codex = "Codex", agy = "Antigravity"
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
    var sourceLabel: String {
        provider == .agy ? (cli ? "Antigravity CLI" : "Antigravity Desktop") : provider.rawValue
    }
}
