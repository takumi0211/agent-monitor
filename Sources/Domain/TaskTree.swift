import Foundation

/// One parent per task. Missing parents become roots and a cycle loses one edge.
struct TaskTree {
    struct Entry {
        let row: Session
        var depth = 0
        var count = 0
        var waiting = 0
        var folded = false
        var context = false
        var uid: String { row.uid }
    }

    private(set) var parents = [String: String]()
    private(set) var children = [String: [String]]()
    private let byID: [String: Session]
    private var roots = [String]()
    private var totals = [String: Int]()
    private var waits = [String: Int]()
    private let context: Set<String>

    init(_ rows: [Session], context: Set<String> = []) {
        self.context = context
        let records = Dictionary(rows.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        byID = records
        for row in rows {
            if let parent = row.parent, records[parent] != nil { parents[row.uid] = parent }
        }
        var visited = Set<String>()
        for row in rows where !visited.contains(row.uid) {
            var chain = [String]()
            var cursor: String? = row.uid
            while let id = cursor, visited.insert(id).inserted {
                chain.append(id)
                cursor = parents[id]
            }
            if let id = cursor, let start = chain.firstIndex(of: id), let root = chain[start...].min() {
                parents[root] = nil
            }
        }
        // Build subtree totals bottom-up. Input order breaks ties between siblings.
        for row in rows {
            if let p = parents[row.uid] { children[p, default: []].append(row.uid) } else { roots.append(row.uid) }
        }
        var order = roots
        var i = 0
        while i < order.count {
            order.append(contentsOf: children[order[i]] ?? [])
            i += 1
        }
        var priority = [String: Int]()
        for id in order.reversed() {
            guard let row = records[id] else { continue }
            let nested = children[id] ?? []
            totals[id] = nested.reduce(context.contains(id) ? 0 : 1) { $0 + (totals[$1] ?? 0) }
            waits[id] = nested.reduce(row.attention ? 1 : 0) { $0 + (waits[$1] ?? 0) }
            priority[id] = min(row.phase.rank, nested.compactMap { priority[$0] }.min() ?? Int.max)
        }
        func first(_ a: String, _ b: String) -> Bool { (priority[a] ?? 9) < (priority[b] ?? 9) }
        roots.sort(by: first)
        children = children.mapValues { $0.sorted(by: first) }
    }

    func ancestors(_ uid: String) -> [String] {
        var result = [String]()
        var next = parents[uid]
        while let id = next {
            result.append(id)
            next = parents[id]
        }
        return result
    }

    func entries(under lead: String? = nil, folded: Set<String> = []) -> [Entry] {
        outline(from: lead.map { children[$0] ?? [] } ?? roots, folded: folded)
    }

    func subtree(root: String, folded: Set<String> = []) -> [Entry] {
        outline(from: [root], folded: folded)
    }

    private func outline(from starts: [String], folded: Set<String>) -> [Entry] {
        var stack = starts.reversed().map { ($0, 0) }
        var result = [Entry]()
        while let (id, depth) = stack.popLast() {
            guard let row = byID[id] else { continue }
            let count = (totals[id] ?? 0) - (context.contains(id) ? 0 : 1)
            result.append(
                Entry(
                    row: row, depth: depth, count: count, waiting: (waits[id] ?? 0) - (row.attention ? 1 : 0),
                    folded: folded.contains(id), context: context.contains(id)))
            if !folded.contains(id) {
                for child in (children[id] ?? []).reversed() { stack.append((child, depth + 1)) }
            }
        }
        return result
    }
}
