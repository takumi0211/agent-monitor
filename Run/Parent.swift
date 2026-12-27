import Darwin
import Foundation

enum Parent {
    static func valid(_ value: String) -> String? {
        let fields = value.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 2, ["claude", "agy", "codex"].contains(String(fields[0])),
            UUID(uuidString: String(fields[1])) != nil
        else { return nil }
        return value.lowercased()
    }

    static func resolve(_ provider: String) -> String? {
        let env = ProcessInfo.processInfo.environment
        if provider == "codex" { return valid("codex:" + (env["CODEX_THREAD_ID"] ?? "")) }
        if provider == "claude" { return valid("claude:" + (env["CLAUDE_CODE_SESSION_ID"] ?? "")) }
        guard provider == "agy" else { return nil }
        var pid = getppid()
        for _ in 0..<32 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
                info.pbi_uid == getuid()
            else { break }
            var name = [CChar](repeating: 0, count: 256)
            guard proc_name(pid, &name, 256) > 0 else { return nil }
            let command = String(cString: name)
            if ["agent-run", "claude", "codex"].contains(command) { return nil }
            if command == provider {
                return Presence.conversation(pid).flatMap { valid("agy:" + $0) }
            }
            pid = pid_t(info.pbi_ppid)
        }
        return nil
    }
}
