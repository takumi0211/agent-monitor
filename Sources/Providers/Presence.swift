import Darwin
import Foundation

enum Presence {
    // Old lock files remain after exit. Only an open presence descriptor is evidence.
    static func conversation(_ pid: pid_t) -> String? {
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
