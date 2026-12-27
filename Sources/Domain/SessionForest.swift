import Foundation

/// Reserve one column per thread before expanding descendants. A wide team must
/// never displace a standalone thread that is already visible in the list.
struct SessionForest {
    var nodes = [Session]()
    var points = [String: CGPoint]()
    let origin = CGPoint(x: 170, y: 13)

    init(tree: TaskTree, folded: Set<String>) {
        let entries = tree.entries(folded: folded)
        let roots = Array(entries.filter { $0.depth == 0 }.prefix(12))
        var remaining = 12 - roots.count
        var branches = [String: [String]]()
        var level = roots.map(\.uid)
        for _ in 0..<2 {
            var next = [String]()
            for id in level where !folded.contains(id) {
                let children = Array((tree.children[id] ?? []).prefix(remaining + 1))
                remaining -= max(0, children.count - 1)
                branches[id] = children
                next += children
            }
            level = next
        }
        let pitch = min(80, 286 / CGFloat(max(1, 11 - remaining)))
        var cursor = 170 - CGFloat(11 - remaining) * pitch / 2
        var positions = [String: CGPoint]()
        func position(_ id: String, depth: Int) -> CGFloat {
            let children = branches[id] ?? []
            let x: CGFloat
            if children.isEmpty {
                x = cursor
                cursor += pitch
            } else {
                let centers = children.map { position($0, depth: depth + 1) }
                x = (centers[0] + centers[centers.count - 1]) / 2
            }
            positions[id] = CGPoint(x: x, y: CGFloat(49 + depth * 36))
            return x
        }
        for root in roots { _ = position(root.uid, depth: 0) }
        points = positions
        nodes = entries.compactMap { positions[$0.uid] == nil ? nil : $0.row }
    }
}
