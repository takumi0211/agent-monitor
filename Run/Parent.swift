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
        guard provider == "claude" || provider == "agy" else { return nil }
        var pid = getppid()
        for _ in 0..<32 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
                info.pbi_uid == getuid()
            else { break }
            var name = [CChar](repeating: 0, count: 256)
            if proc_name(pid, &name, 256) > 0 && String(cString: name) == provider {
                if provider == "agy" { return Presence.conversation(pid).flatMap { valid("agy:" + $0) } }
                let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                    ".claude/sessions/\(pid).json")
                guard let data = try? Data(contentsOf: file),
                    let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                    record["pid"] as? Int32 == pid, let id = record["sessionId"] as? String,
                    let stamp = record["procStart"] as? String
                else { return nil }
                let format = DateFormatter()
                format.locale = Locale(identifier: "en_US_POSIX")
                format.timeZone = TimeZone(secondsFromGMT: 0)
                format.dateFormat = "EEE MMM d HH:mm:ss yyyy"
                guard let date = format.date(from: stamp),
                    abs(date.timeIntervalSince1970 - Double(info.pbi_start_tvsec)) <= 2
                else { return nil }
                return valid("claude:" + id)
            }
            pid = pid_t(info.pbi_ppid)
        }
        return nil
    }
}
