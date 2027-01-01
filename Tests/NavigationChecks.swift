import Foundation

struct NavigationChecks {
    static let base = Date(timeIntervalSince1970: 1_800_000_000)

    static func row(_ id: String, _ phase: Phase = .running, parent: String? = nil) -> Session {
        Session(
            id: id, provider: .claude, title: id, phase: phase, updated: base,
            parent: parent.map { Provider.claude.rawValue + $0 })
    }
    static func team() -> [Session] {
        [row("lead"), row("other")]
            + (0..<40).map { row("child-\($0)", $0 == 0 ? .waiting : .done, parent: "lead") }
            + [row("nested", parent: "other")]
    }

    static func branches() {
        for count in [44, 128] {
            let large = [row("lead")] + (0..<count).map { row("child-\($0)", parent: "lead") }
                + [row("nested", parent: "child-0"), row("deep", parent: "nested")]
            let tree = TaskTree(large)
            let entries = tree.entries(under: large[0].uid)
            let levels = BranchLevel.make(entries, pages: [:])
            precondition(levels.count == 3 && levels[0].count == (count + 7) / 8)
            let first = levels[0]
            let all = (0..<first.count).flatMap { first.slice($0).map(\.uid) }
            precondition(all == large[1...count].map(\.uid))
            let forest = BranchLevel.make(tree.entries(), pages: [1: first.count - 1])
            precondition(forest[0].index == 0 && forest[1].index == first.count - 1)
            precondition(forest[1].origins[large[0].uid] == 170)
            precondition(forest.count == 2)
            let folded = BranchLevel.make(tree.entries(folded: [large[0].uid]), pages: [:])
            precondition(folded.count == 1 && folded[0].nodes.count == 1)
        }
        let nested = TaskTree(team()).entries()
        let before = BranchLevel.make(nested, pages: [:])
        let after = BranchLevel.make(nested, pages: [1: 5])
        precondition(before[1].origins == after[1].origins && after[1].origins.count == 2)
        precondition(after[1].slice(5).last?.row.id == "nested")
        let rows = team()
        let child = rows[35]
        for scope in TaskScope.allCases {
            var nav = Navigation()
            nav.show(scope)
            nav.track(child.uid, .branch, inside: true)
            nav.revealBranch(child, rows: rows, seen: base)
            precondition(nav.scope == (scope == .all ? .all : .team) && nav.pin?.uid == child.uid)
            precondition(nav.jump?.uid == child.uid && nav.hover == nil)
            precondition(nav.filtered(rows).contains { $0.uid == child.uid })
            var dismissed = nav
            dismissed.track(child.uid, .row, inside: true)
            dismissed.dismissTransientState()
            precondition(dismissed.hover == nil && dismissed.jump == nil && dismissed.pin?.uid == child.uid)
            // The late exit event from the removed diagram changes nothing.
            nav.track(child.uid, .branch, inside: false)
            precondition(nav.jump?.uid == child.uid)

            // Going back and choosing the same branch must scroll again.
            let first = nav.jump
            nav.close()
            precondition(nav.pin == nil && nav.jump == nil)
            nav.revealBranch(child, rows: rows, seen: base)
            precondition(nav.jump?.uid == child.uid && nav.jump != first)

            // Only the current scroll can finish, and the task stays inspected.
            nav.finish(first!)
            precondition(nav.jump != nil)
            nav.finish(nav.jump!)
            precondition(nav.jump == nil && nav.pin?.uid == child.uid)
        }

        // Without a parent the diagram shows every session.
        let flat = [row("a"), row("b")]
        var nav = Navigation()
        nav.show(.waiting)
        nav.revealBranch(flat[1], rows: flat, seen: nil)
        precondition(nav.scope == .all && nav.jump?.uid == flat[1].uid)
    }

    static func rowClicks() {
        let rows = team()
        let a = rows[3]
        let b = rows[4]
        var nav = Navigation()
        nav.show(.all)
        nav.track(a.uid, .row, inside: true)
        let list = nav.listID(rows)
        nav.toggle(a, rows: rows, seen: base)
        precondition(nav.pin?.uid == a.uid && nav.jump == nil && nav.hover?.uid == a.uid)
        precondition(nav.scope == .all && nav.listID(rows) == list)
        nav.toggle(b, rows: rows, seen: base)
        precondition(nav.pin?.uid == b.uid && nav.jump == nil)
        nav.toggle(b, rows: rows, seen: base)
        precondition(nav.pin == nil && nav.jump == nil)

        // A row click cancels a pending branch scroll.
        nav.reveal(a, rows: rows, seen: base)
        precondition(nav.jump?.uid == a.uid)
        nav.toggle(b, rows: rows, seen: base)
        precondition(nav.jump == nil && nav.pin?.uid == b.uid)
    }

    // The lead in the diagram opens without changing scope and scrolls only if it is listed.
    static func leadClicks() {
        let rows = team()
        let lead = rows[0]
        for (scope, listed) in [(TaskScope.team, true), (.all, true), (.live, true), (.waiting, false)] {
            var nav = Navigation()
            nav.show(.all)
            nav.reveal(rows[5], rows: rows, seen: base)
            nav.show(scope)
            nav.reveal(lead, rows: rows, seen: base)
            precondition(nav.scope == scope && nav.pin?.uid == lead.uid)
            precondition(nav.jump?.uid == (listed ? lead.uid : nil))
        }
        // The team root replaces the pending scroll to a child.
        var nav = Navigation()
        nav.revealBranch(rows[5], rows: rows, seen: base)
        nav.reveal(lead, rows: rows, seen: base)
        precondition(nav.jump?.uid == lead.uid && nav.pin?.uid == lead.uid)
    }

    static func hover() {
        var rows = team()
        let a = rows[2]
        let b = rows[3]
        var nav = Navigation()
        // Entering the next target can be reported before leaving the previous one.
        nav.track(a.uid, .row, inside: true)
        nav.track(b.uid, .row, inside: true)
        nav.track(a.uid, .row, inside: false)
        precondition(nav.hover?.uid == b.uid)
        // An exit from the diagram does not clear the same task's row.
        nav.track(b.uid, .branch, inside: false)
        precondition(nav.hover?.source == .row)
        nav.show(.waiting)
        precondition(nav.hover == nil)

        // A row that leaves the current scope cannot stay hovered.
        nav.track(a.uid, .row, inside: true)
        nav.refresh(rows, at: base)
        precondition(nav.hover?.uid == a.uid)
        rows[2].phase = .done
        nav.refresh(rows, at: base)
        precondition(nav.hover == nil)

        // A branch stays hovered even when the list hides its task.
        nav.track(b.uid, .branch, inside: true)
        nav.refresh(rows, at: base)
        precondition(nav.hover?.uid == b.uid)
        rows.remove(at: 3)
        nav.refresh(rows, at: base)
        precondition(nav.hover == nil)
    }

    static func leads() {
        var rows = [
            row("idle", .idle), row("busy", .done), row("blocked", .done),
            row("i", .done, parent: "idle"), row("r", .running, parent: "busy"),
            row("w", .approval, parent: "blocked"),
        ]
        var nav = Navigation()
        precondition(nav.lead(rows)?.id == "blocked")
        rows[5].phase = .done
        precondition(nav.lead(rows)?.id == "busy")
        rows[4].phase = .done
        precondition(nav.lead(rows)?.id == "idle")
        rows[2].phase = .running
        precondition(nav.lead(rows)?.id == "blocked")
        nav.adopt(lead: rows[1].uid)
        precondition(nav.lead(rows)?.id == "busy")

        // A chosen lead that is missing for one scan comes back; until then the fallback is stable.
        nav.showTeam(of: rows[0].uid)
        let partial = Array(rows.dropFirst())
        precondition(nav.lead(partial)?.id == "busy")
        nav.adopt(lead: rows[2].uid)
        precondition(nav.lead(partial)?.id == "blocked")
        precondition(nav.lead(rows)?.id == "idle")

        // Opening a branch, row or lead of the fallback team keeps it when the chosen lead returns.
        nav.adopt(lead: rows[1].uid)
        var branch = nav
        var click = nav
        var lead = nav
        branch.revealBranch(rows[4], rows: partial, seen: base)
        click.toggle(rows[4], rows: partial, seen: base)
        lead.reveal(rows[1], rows: partial, seen: base)
        for opened in [branch, click, lead] {
            precondition(opened.lead(rows)?.id == "busy" && opened.filtered(rows).map(\.id) == ["busy", "r"])
            precondition(opened.listID(rows) == opened.listID(partial))
        }
        precondition(branch.jump?.uid == rows[4].uid)

        // A selection in All also updates the linked diagram.
        nav.show(.all)
        nav.toggle(rows[4], rows: partial, seen: base)
        precondition(nav.lead(rows)?.id == "busy")
    }

    static func pinsAndLists() {
        var rows = team()
        let child = rows[2]
        let later = base.addingTimeInterval(5)
        var nav = Navigation()
        nav.adopt(lead: rows[0].uid)
        nav.toggle(child, rows: rows, seen: base)
        rows[2].phase = .done
        nav.refresh(rows, at: later)
        precondition(nav.pin?.phase == .done && nav.pinSeen == later)
        rows.remove(at: 2)
        nav.refresh(rows, at: later.addingTimeInterval(5))
        precondition(nav.inspected(rows)?.uid == child.uid && nav.pinSeen == later)

        // Only the Team list is rebuilt when the lead changes.
        let teamID = nav.listID(rows)
        nav.showTeam(of: rows[1].uid)
        precondition(nav.pin == nil && nav.listID(rows) != teamID)
        precondition(nav.filtered(rows).map(\.id) == ["other", "nested"])
        nav.show(.all)
        let allID = nav.listID(rows)
        nav.showTeam(of: rows[0].uid)
        nav.show(.all)
        precondition(nav.lead(rows)?.id == "lead" && nav.listID(rows) == allID)
    }

    static func drafts() {
        let a = row("a")
        let b = row("b")
        var drafts = TaskDrafts()
        drafts.begin(a, name: "A", goal: "")
        drafts.begin(b, name: "B", goal: "")
        precondition(drafts[a.uid] == nil && drafts.current?.id == b.uid)

        var edited = drafts.current!
        edited.name = "Renamed"
        drafts.update(edited)
        drafts.begin(a, name: "A", goal: "")
        precondition(drafts.current?.id == a.uid && drafts[b.uid]?.name == "Renamed")
        drafts.begin(b, name: "B", goal: "")
        precondition(drafts.current?.name == "Renamed")
        // Selecting another task prunes, which must keep unsaved text on screen.
        drafts.prune()
        precondition(drafts.current?.name == "Renamed")

        // Saving twice must not consume another task's draft.
        var other = TaskDraft(row: a, name: "A", goal: "")
        drafts.begin(a, name: "A", goal: "")
        other.goal = "Goal"
        drafts.update(other)
        precondition(drafts.remove(a.uid)?.goal == "Goal")
        precondition(drafts.remove(a.uid) == nil && drafts.current?.id == b.uid)
        drafts.update(other)
        precondition(drafts[a.uid] == nil)
    }

    static func mixedThreads() {
        let desktop = Session(id: "desktop", provider: .agy, title: "Desktop", phase: .running, updated: base)
        let lead = row("lead")
        let children = (0..<12).map { row("worker-\($0)", .done, parent: "lead") }
        let rows = [lead, desktop] + children + [row("extra", .done), row("grandchild", parent: "worker-0")]
        var nav = Navigation(initialScope: .all)
        nav.select(lead.uid)
        precondition(nav.diagramLead(rows) == nil)
        let tree = TaskTree(rows)
        let open = SessionForest(tree: tree, folded: [])
        precondition(open.points[desktop.uid]?.y == open.points[lead.uid]?.y)
        precondition(open.points[children[0].uid]?.y == 130)
        precondition(open.points[row("grandchild").uid]?.y == 180)
        precondition(open.points.values.allSatisfy { (26...314).contains($0.x) })
        nav.foldBranch(lead.uid)
        let closed = SessionForest(tree: tree, folded: nav.foldedBranches)
        precondition(closed.nodes.count == 3 && closed.points[desktop.uid] != nil)
        nav.show(.team)
        precondition(nav.diagramLead(rows)?.uid == lead.uid)
        nav.show(.live)
        nav.revealBranch(desktop, rows: rows, seen: base)
        precondition(nav.scope == .all && nav.jump?.uid == desktop.uid)
    }

    static func hierarchy() {
        mixedThreads()
        let a = row("a")
        let b = row("b")
        let child = row("c", parent: "a")
        let leaf = row("d", .approval, parent: "c")
        let rows = [b, a, child, row("e", parent: "b"), leaf]
        var nav = Navigation(initialScope: .all)
        var transition = Navigation(initialScope: .all)
        transition.select(a.uid)
        transition.fold(a.uid)
        transition.fold(child.uid)
        transition.switchScope(.team, rows: rows)
        precondition(transition.folded == [child.uid])
        transition.refresh([a, b], at: base)
        transition.refresh(rows, at: base.addingTimeInterval(5))
        precondition(transition.folded == [child.uid])
        transition.refresh([a, b], at: base.addingTimeInterval(10))
        transition.refresh([a, b], at: base.addingTimeInterval(15))
        precondition(transition.folded.isEmpty)
        var teamNav = Navigation()
        teamNav.showTeam(of: a.uid)
        let outline = teamNav.entries(rows, context: [])
        precondition(outline.map { $0.row.id } == ["a", "c", "d"])
        precondition(outline.map(\.depth) == [0, 1, 2])
        precondition(outline[0].count == 2 && outline[0].waiting == 1)
        teamNav.fold(child.uid)
        teamNav.fold(a.uid)
        teamNav.refresh(rows, at: base)
        let collapsed = teamNav.entries(rows, context: [a.uid])
        precondition(collapsed.count == 1 && collapsed[0].context && collapsed[0].folded)
        precondition(collapsed[0].waiting == 1 && collapsed[0].count == 2)
        teamNav.fold(a.uid)
        precondition(teamNav.entries(rows, context: []).map(\.uid) == [a.uid, child.uid])
        precondition(teamNav.foldedBranches.isEmpty)
        teamNav.revealBranch(leaf, rows: rows, seen: base)
        precondition(teamNav.folded.isEmpty && teamNav.jump?.uid == leaf.uid)
        teamNav.showTeam(of: child.uid)
        precondition(teamNav.entries(rows, context: []).map(\.depth) == [0, 1])
        let tree = TaskTree(rows)
        let all = tree.entries()
        precondition(all.map { $0.row.id } == ["a", "c", "d", "b", "e"])
        precondition(all[0].waiting == 1 && all[0].count == 2 && all[2].depth == 2)
        precondition(nav.lead(rows)?.uid == a.uid)
        nav.select(a.uid)
        nav.foldBranch(child.uid)
        nav.refresh(rows, at: base)
        precondition(nav.folded.isEmpty && nav.foldedBranches.contains(child.uid))
        precondition(tree.entries(under: a.uid, folded: nav.foldedBranches).map(\.uid) == [child.uid])
        nav.foldBranch(a.uid)
        nav.foldBranch(a.uid)
        precondition(nav.foldedBranches == [child.uid])
        nav.foldBranch(child.uid)
        nav.fold(child.uid)
        nav.fold(a.uid)
        nav.refresh(rows, at: base)
        precondition(nav.entries(rows, context: []).map { $0.row.id } == ["a", "b", "e"])
        nav.revealBranch(leaf, rows: rows, seen: base)
        precondition(nav.folded.isEmpty && nav.jump?.uid == leaf.uid && nav.scope == .all)
        nav.cycle(1, rows: rows)
        precondition(nav.lead(rows)?.uid == b.uid && nav.jump?.uid == b.uid && nav.pin == nil)
        nav.cycle(-1, rows: rows)
        precondition(nav.lead(rows)?.uid == a.uid)
        nav.fold(a.uid)
        nav.show(.waiting)
        precondition(nav.entries(rows, context: []).map(\.uid) == [leaf.uid])
        nav.show(.all)
        nav.select(child.uid)
        nav.revealBranch(leaf, rows: rows, seen: base)
        nav.close()
        precondition(nav.lead(rows)?.uid == child.uid)
        let cycle = TaskTree([row("a", parent: "b"), row("b", parent: "a"), row("orphan", parent: "absent")])
        precondition(cycle.entries().count == 3 && cycle.ancestors(a.uid).isEmpty)
        let expired = TaskTree(rows, context: [child.uid]).entries()
        precondition(expired[0].count == 1 && expired[1].context)
    }

    static func run() {
        hierarchy()
        branches()
        rowClicks()
        leadClicks()
        hover()
        leads()
        pinsAndLists()
        drafts()
        print("Navigation OK")
    }
}
