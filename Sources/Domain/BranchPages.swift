import Foundation

/// Each level owns its page. Only children of the visible parents enter the next level.
struct BranchLevel {
    static let capacity = 8
    let nodes: [TaskTree.Entry]
    let index: Int
    let origins: [String: CGFloat]
    var count: Int { (nodes.count + Self.capacity - 1) / Self.capacity }
    var height: CGFloat { count > 1 ? 62 : 48 }

    func slice(_ page: Int) -> ArraySlice<TaskTree.Entry> {
        nodes.dropFirst(page * Self.capacity).prefix(Self.capacity)
    }

    func x(_ slot: Int) -> CGFloat {
        let size = slice(slot / Self.capacity).count
        let pitch = min(78, (count > 1 ? 244 : 282) / CGFloat(max(1, size - 1)))
        return 170 + (CGFloat(slot % Self.capacity) - CGFloat(size - 1) / 2) * pitch
    }

    static func make(_ entries: [TaskTree.Entry], pages: [Int: Int]) -> [BranchLevel] {
        var result = [BranchLevel]()
        var origins = [String: CGFloat]()
        let levels = Dictionary(grouping: entries, by: \.depth)
        var reset = false
        for depth in 0..<levels.count {
            let rows = (levels[depth] ?? []).filter {
                depth == 0 || $0.row.parent.flatMap { origins[$0] } != nil
            }
            guard !rows.isEmpty else { break }
            let requested = reset ? 0 : pages[depth] ?? 0
            let index = max(0, min(requested, (rows.count - 1) / capacity))
            if requested != index { reset = true }
            let level = BranchLevel(nodes: rows, index: index, origins: origins)
            result.append(level)
            origins.removeAll()
            for slot in level.slice(index).indices {
                origins[rows[slot].uid] = level.x(slot)
            }
        }
        return result
    }
}
