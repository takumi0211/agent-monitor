import Darwin
import Foundation

/// Observe the current user's CLI processes, without launching a provider.
struct LiveCLI {
    let pid: pid_t
    let started: Date
    let model: String?
    let printing: Bool
    let conversation: String?

    var codexThread: String?
    var request = ""

    static func scan(excerpts: Bool = false) -> [LiveCLI] {
        let name = "agy"
        let size = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)
        guard size > 0 else { return [] }
        var ids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.stride + 32)
        let bytes = ids.withUnsafeMutableBytes {
            proc_listpids(UInt32(PROC_UID_ONLY), getuid(), $0.baseAddress, Int32($0.count))
        }
        guard bytes > 0 else { return [] }
        return ids.prefix(Int(bytes) / MemoryLayout<pid_t>.stride).compactMap { pid in
            var buffer = [CChar](repeating: 0, count: 256)
            guard pid > 1, proc_name(pid, &buffer, 256) > 0, String(cString: buffer) == name else { return nil }
            var info = proc_bsdinfo()
            let n = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, n) == n, info.pbi_uid == getuid() else {
                return nil
            }
            guard let conversation = presence(pid) else { return nil }
            let flags = flags(pid, excerpts: excerpts)
            return Self(
                pid: pid, started: Date(timeIntervalSince1970: Double(info.pbi_start_tvsec)),
                model: flags.0, printing: flags.1, conversation: conversation, codexThread: flags.3,
                request: flags.2)
        }
    }

    private static func claudeFlags(_ pid: pid_t, excerpts: Bool) -> (String?, Bool, String, String?)? {
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, 4096) > 0 else { return nil }
        let executable = String(cString: path)
        guard executable.contains("/claude/versions/") || executable.hasSuffix("/claude") else { return nil }
        return flags(pid, excerpts: excerpts)
    }

    private static func flags(_ pid: pid_t, excerpts: Bool) -> (String?, Bool, String, String?) {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var count = Int(ARG_MAX)
        var bytes = [UInt8](repeating: 0, count: count)
        guard sysctl(&mib, 3, &bytes, &count, nil, 0) == 0, count > 4 else { return (nil, false, "", nil) }
        // Parse exactly argc entries. Only print jobs can inherit a thread link.
        let argc = bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 0, let zero = bytes[4..<count].firstIndex(of: 0) else { return (nil, false, "", nil) }
        var start = zero
        while start < count && bytes[start] == 0 { start += 1 }
        var model: String?
        var printing = false
        var request = ""
        var promptNext = false
        var next = false
        guard argc > 1 else { return (nil, false, "", nil) }
        for _ in 0..<argc {
            guard start < count, let end = bytes[start..<count].firstIndex(of: 0) else { break }
            defer { start = end + 1 }
            // Only the immediate argument to an explicit print flag can be a request.
            if promptNext {
                promptNext = false
                if start < end, bytes[start] != 45 {
                    if excerpts {
                        let head = bytes[start..<min(end, start + 1600)]
                        let text = String(decoding: head, as: UTF8.self)
                        request = Luna.clean(
                            String(text.prefix(400)),
                            cut: end - start > head.count || text.count > 400)
                    }
                    continue
                }
            }
            guard end - start < 128 else {
                next = false
                continue
            }
            let arg = String(decoding: bytes[start..<end], as: UTF8.self)
            if next || arg.hasPrefix("--model=") {
                let value = next ? arg : String(arg.dropFirst(8))
                if value.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9._-]{0,79}$"#, options: .regularExpression) != nil {
                    model = value
                }
                next = false
            } else if arg == "-p" || arg == "--print" {
                printing = true
                promptNext = true
            } else if arg == "--model" || arg == "-m" {
                next = true
            }
        }
        let launcher = printing && start < count ? codexID(bytes[start..<count]) : nil
        return (model, printing, request, launcher)
    }

    // Match the exact key before decoding. Never turn unrelated environment entries into strings.
    static func codexID(_ environment: ArraySlice<UInt8>) -> String? {
        let key = Array("CODEX_THREAD_ID=".utf8)
        for field in environment.split(separator: 0) where field.starts(with: key) {
            guard field.count == key.count + 36 else { return nil }
            let value = String(decoding: field.dropFirst(key.count), as: UTF8.self)
            return UUID(uuidString: value)?.uuidString.lowercased()
        }
        return nil
    }

    // Old lock files remain after exit. Only an open presence descriptor is evidence.
    private static func presence(_ pid: pid_t) -> String? {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            ".gemini/antigravity-cli/presence"
        ).path
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return nil }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride + 16)
        let bytes = fds.withUnsafeMutableBytes {
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count))
        }
        guard bytes > 0 else { return nil }
        for fd in fds.prefix(Int(bytes) / stride) where fd.proc_fdtype == PROX_FDTYPE_VNODE {
            var file = vnode_fdinfowithpath()
            let n = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &file, n) == n else { continue }
            let path = withUnsafeBytes(of: file.pvip.vip_path) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            guard path.hasPrefix(folder + "/"), path.hasSuffix(".lock") else { continue }
            let id = String(path.dropFirst(folder.count + 1).dropLast(5))
            if UUID(uuidString: id) != nil { return id }
        }
        return nil
    }
}

extension LiveCLI {
    static func overlay(_ sessions: [Session], agy: [LiveCLI], now: Date, excerpts: Bool = false) -> [Session] {
        var rows = sessions
        for i in rows.indices where rows[i].provider == .claude && rows[i].parent == nil {
            let need = excerpts && rows[i].request.isEmpty && (rows[i].phase == .running || rows[i].attention)
            guard let pid = rows[i].pid,
                let info = claudeFlags(pid, excerpts: need)
            else { continue }
            rows[i].codexLauncher = info.3
            if rows[i].model == nil { rows[i].model = info.0 }
            if need { rows[i].request = info.2 }
        }
        for cli in agy {
            guard let id = cli.conversation, cli.printing else { continue }
            let key = id.lowercased()
            if let i = rows.firstIndex(where: { $0.provider == .agy && $0.id.lowercased() == key }) {
                rows[i].codexLauncher = cli.codexThread
                rows[i].pid = cli.pid
                rows[i].cli = true
                rows[i].model = cli.model ?? rows[i].model
                if !rows[i].attention && (rows[i].phase == .unknown || rows[i].updated < cli.started) {
                    rows[i].phase = .running
                    rows[i].started = cli.started
                    rows[i].updated = now
                    rows[i].indexPending = true
                    rows[i].request = cli.request
                    rows[i].note = "Live CLI · waiting for index"
                }
            } else {
                let start = min(now, cli.started)
                rows.append(
                    Session(
                        id: id, provider: .agy, title: "Antigravity CLI · " + String(id.prefix(6)),
                        phase: .running, started: start, updated: now,
                        intervals: [DateInterval(start: start, end: now)], pid: cli.pid,
                        note: "Live CLI · waiting for index", cli: true, request: cli.request, model: cli.model,
                        indexPending: true, codexLauncher: cli.codexThread))
            }
        }
        return rows
    }
}
