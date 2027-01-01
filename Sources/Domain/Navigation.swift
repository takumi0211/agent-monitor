import Foundation

enum TaskScope: String, CaseIterable, Identifiable {
    case team = "Team"
    case all = "All"
    case live = "Live"
    case waiting = "Waiting"
    var id: String { rawValue }
}

// Selection state for the dashboard, kept free of views so it can be tested directly.
struct Navigation {
    enum Source { case branch, row }
    struct Hover: Equatable {
        let uid: String
        let source: Source
    }
    // The serial makes every request distinct, so revealing the same task twice scrolls twice.
    struct Jump: Equatable {
        let uid: String
        let serial: Int
    }

    private(set) var scope: TaskScope
    init(initialScope: TaskScope = .team) { scope = initialScope }
    // The team the user picked, and the one shown automatically while there is no such team.
    private var chosen: String?
    private var adopted: String?
    private(set) var hover: Hover?
    private(set) var jump: Jump?
    private(set) var pin: Session?
    private(set) var pinSeen: Date?
    private var serial = 0
    private(set) var folded = Set<String>()

    private var missingFolds = Set<String>()

    // Keep the diagram independent of the right-hand outline.
    private(set) var foldedBranches = Set<String>()

    mutating func dismissTransientState() {
        hover = nil
        jump = nil
    }

    mutating func foldBranch(_ uid: String) {
        if !foldedBranches.insert(uid).inserted { foldedBranches.remove(uid) }
        if hover?.source == .branch { hover = nil }
    }

    mutating func fold(_ uid: String) {
        missingFolds.remove(uid)
        if !folded.insert(uid).inserted { folded.remove(uid) }
        hover = nil
        jump = nil
    }

    mutating func select(_ uid: String) {
        chosen = uid
        hover = nil
        close()
    }

    mutating func cycle(_ offset: Int, rows: [Session]) {
        let tree = TaskTree(rows)
        let teams = tree.entries().filter { $0.depth == 0 && $0.count > 0 }.sorted { $0.uid < $1.uid }
        guard teams.count > 1, let current = lead(rows) else { return }
        let top = tree.ancestors(current.uid).last ?? current.uid
        let i = teams.firstIndex { $0.uid == top } ?? 0
        let next = teams[(i + offset + teams.count) % teams.count].uid
        select(next)
        if activeScope(rows) == .all {
            folded.remove(next)
            serial += 1
            jump = Jump(uid: next, serial: serial)
        }
    }

    func entries(_ rows: [Session], context: Set<String>) -> [TaskTree.Entry] {
        switch activeScope(rows) {
        case .all: return TaskTree(rows, context: context).entries(folded: folded)
        case .team:
            guard let root = lead(rows) else { return [] }
            return TaskTree(rows, context: context).subtree(root: root.uid, folded: folded)
        case .live, .waiting: return filtered(rows).map { TaskTree.Entry(row: $0) }
        }
    }

    func leads(_ rows: [Session]) -> [Session] {
        let ids = Set(TaskTree(rows).children.keys)
        return rows.filter { ids.contains($0.uid) }
    }
    func lead(_ rows: [Session]) -> Session? {
        let leads = self.leads(rows)
        if let known = leads.first(where: { $0.uid == chosen }) ?? leads.first(where: { $0.uid == adopted }) {
            return known
        }
        let roots = TaskTree(rows).entries().filter { $0.depth == 0 && $0.count > 0 }
        return roots.first { $0.waiting > 0 || $0.row.attention }?.row
            ?? roots.first?.row
    }
    func diagramLead(_ rows: [Session]) -> Session? {
        guard let selected = lead(rows) else { return nil }
        if scope == .team { return selected }
        let roots = TaskTree(rows).entries().filter { $0.depth == 0 }
        return roots.count == 1 ? roots.first?.row : nil
    }
    func members(_ rows: [Session]) -> [Session] {
        guard let lead = self.lead(rows) else { return [] }
        return TaskTree(rows).entries(under: lead.uid).map(\.row)
    }
    // Team is meaningless without a parent, so it falls back to All.
    func activeScope(_ rows: [Session]) -> TaskScope {
        scope == .team && lead(rows) == nil ? .all : scope
    }
    func filtered(_ rows: [Session]) -> [Session] {
        switch activeScope(rows) {
        case .team:
            guard let root = lead(rows) else { return [] }
            return TaskTree(rows).subtree(root: root.uid).map(\.row)
        case .all: return rows
        case .live: return rows.filter { $0.phase == .running || $0.attention }
        case .waiting: return rows.filter { $0.attention }
        }
    }
    // Only Team depends on the lead, so other lists keep their scroll position when it changes.
    func listID(_ rows: [Session]) -> String {
        let active = activeScope(rows)
        return active.rawValue + (active == .team ? lead(rows)?.uid ?? "" : "")
    }
    func inspected(_ rows: [Session]) -> Session? {
        guard let pin else { return nil }
        return rows.first { $0.uid == pin.uid } ?? pin
    }

    // Keeps an automatic lead stable as phases change, without replacing the user's choice.
    mutating func adopt(lead uid: String) { adopted = uid }
    mutating func show(_ value: TaskScope) {
        scope = value
        hover = nil
        close()
    }
    mutating func switchScope(_ next: TaskScope, rows: [Session]) {
        if next == .team, scope != .team, let root = lead(rows) {
            folded.remove(root.uid)
        }
        show(next)
    }

    mutating func showTeam(of uid: String) {
        chosen = uid
        folded.remove(uid)
        show(.team)
    }
    mutating func close() {
        pin = nil
        jump = nil
    }
    // A completed scroll must not replay when the list or popover reappears.
    mutating func finish(_ done: Jump) { if jump == done { jump = nil } }

    // Inspecting from a team counts as choosing it, so a returning lead cannot switch the list.
    private mutating func inspect(_ row: Session, rows: [Session], seen: Date?) {
        pin = row
        pinSeen = seen
        if activeScope(rows) == .team {
            chosen = lead(rows)?.uid
        } else {
            let tree = TaskTree(rows)
            let path = tree.ancestors(row.uid)
            if let current = lead(rows), current.uid == row.uid || path.contains(current.uid) {
                chosen = current.uid
            } else if let root = path.last {
                chosen = root
            } else if tree.children[row.uid] != nil {
                chosen = row.uid
            }
        }
    }
    // A row is already under the pointer or keyboard focus, so activating it never scrolls.
    mutating func toggle(_ row: Session, rows: [Session], seen: Date?) {
        let closing = pin?.uid == row.uid
        close()
        if !closing { inspect(row, rows: rows, seen: seen) }
    }
    // The diagram is replaced by the inspector and may never report the pointer leaving.
    mutating func reveal(_ node: Session, rows: [Session], seen: Date?) {
        hover = nil
        close()
        inspect(node, rows: rows, seen: seen)
        // An unlisted target would leave a request that fires whenever its row shows up.
        guard filtered(rows).contains(where: { $0.uid == node.uid }) else { return }
        folded.subtract(TaskTree(rows).ancestors(node.uid))
        serial += 1
        jump = Jump(uid: node.uid, serial: serial)
    }
    mutating func revealBranch(_ node: Session, rows: [Session], seen: Date?) {
        if scope != .all {
            scope = members(rows).contains(where: { $0.uid == node.uid }) ? .team : .all
        }
        reveal(node, rows: rows, seen: seen)
    }
    // Enter and exit can arrive out of order, so an exit only clears its own target.
    mutating func track(_ uid: String, _ source: Source, inside: Bool) {
        let target = Hover(uid: uid, source: source)
        if inside { hover = target } else if hover == target { hover = nil }
    }
    // Keeps the pin at its last observed state, so a vanished task shows when it was last seen.
    mutating func refresh(_ rows: [Session], at date: Date?) {
        // A provider can miss a single poll while its database is busy.
        let absent = folded.subtracting(rows.map(\.uid))
        folded.subtract(missingFolds.intersection(absent))
        missingFolds = absent.intersection(folded)
        foldedBranches.formIntersection(rows.compactMap(\.parent))
        if let pin, let fresh = rows.first(where: { $0.uid == pin.uid }) {
            self.pin = fresh
            pinSeen = date
        }
        if let hover {
            let visible = hover.source == .row ? filtered(rows) : diagramLead(rows) == nil ? rows : members(rows)
            if !visible.contains(where: { $0.uid == hover.uid }) { self.hover = nil }
        }
    }
}
