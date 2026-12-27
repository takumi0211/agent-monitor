import Foundation

struct TaskDraft: Identifiable {
    let row: Session
    let originalName: String
    let originalGoal: String
    var name: String
    var goal: String

    init(row: Session, name: String, goal: String) {
        self.row = row
        originalName = name
        originalGoal = goal
        self.name = name
        self.goal = goal
    }

    var id: String { row.uid }
    var nameChanged: Bool { Self.trim(name) != Self.trim(originalName) }
    var goalChanged: Bool { Self.trim(goal) != Self.trim(originalGoal) }
    var changed: Bool { nameChanged || goalChanged }

    private static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

// Unsaved edits, one per task. The most recently opened one is on screen.
struct TaskDrafts {
    private var items = [TaskDraft]()

    init() {}

    var current: TaskDraft? { items.last }
    subscript(id: String) -> TaskDraft? { items.first { $0.id == id } }

    mutating func prune() { items.removeAll { !$0.changed } }
    mutating func begin(_ row: Session, name: String, goal: String) {
        prune()
        items.append(remove(row.uid) ?? TaskDraft(row: row, name: name, goal: goal))
    }
    // Ignores late text field updates for a draft that was already saved or cancelled.
    mutating func update(_ draft: TaskDraft) {
        if let i = items.firstIndex(where: { $0.id == draft.id }) { items[i] = draft }
    }
    @discardableResult mutating func remove(_ id: String) -> TaskDraft? {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return nil }
        return items.remove(at: i)
    }
}
