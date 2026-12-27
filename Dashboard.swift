import SwiftUI

enum TaskScope: String, CaseIterable, Identifiable {
    case team = "Team", all = "All", live = "Live", waiting = "Waiting"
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

    private(set) var scope: TaskScope = .team
    // The team the user picked, and the one shown automatically while there is no such team.
    private var chosen: String?
    private var adopted: String?
    private(set) var hover: Hover?
    private(set) var jump: Jump?
    private(set) var pin: Session?
    private(set) var pinSeen: Date?
    private var serial = 0

    func leads(_ rows:[Session]) -> [Session] {
        let ids = Set(rows.compactMap(\.parent))
        return rows.filter { ids.contains($0.uid) }
    }
    func lead(_ rows:[Session]) -> Session? {
        let leads = self.leads(rows)
        if let known = leads.first(where:{ $0.uid == chosen }) ?? leads.first(where:{ $0.uid == adopted }) { return known }
        let waiting = Set(rows.filter(\.attention).compactMap(\.parent))
        let running = Set(rows.filter { $0.phase == .running }.compactMap(\.parent))
        return leads.first { waiting.contains($0.uid) }
            ?? leads.first { $0.phase == .running || running.contains($0.uid) }
            ?? leads.first
    }
    func members(_ rows:[Session]) -> [Session] {
        guard let lead = self.lead(rows) else { return [] }
        return rows.filter { $0.parent == lead.uid }
    }
    // Team is meaningless without a parent, so it falls back to All.
    func activeScope(_ rows:[Session]) -> TaskScope {
        scope == .team && lead(rows) == nil ? .all : scope
    }
    func filtered(_ rows:[Session]) -> [Session] {
        switch activeScope(rows) {
        case .team: return members(rows)
        case .all: return rows
        case .live: return rows.filter { $0.phase == .running || $0.attention }
        case .waiting: return rows.filter { $0.attention }
        }
    }
    // Only Team depends on the lead, so other lists keep their scroll position when it changes.
    func listID(_ rows:[Session]) -> String {
        let active = activeScope(rows)
        return active.rawValue + (active == .team ? lead(rows)?.uid ?? "" : "")
    }
    func inspected(_ rows:[Session]) -> Session? {
        guard let pin else { return nil }
        return rows.first { $0.uid == pin.uid } ?? pin
    }

    // Keeps an automatic lead stable as phases change, without replacing the user's choice.
    mutating func adopt(lead uid:String) { adopted = uid }
    mutating func show(_ value:TaskScope) { scope = value; hover = nil; close() }
    mutating func showTeam(of uid:String) { chosen = uid; show(.team) }
    mutating func close() { pin = nil; jump = nil }
    // A completed scroll must not replay when the list or popover reappears.
    mutating func finish(_ done:Jump) { if jump == done { jump = nil } }

    // Inspecting from a team counts as choosing it, so a returning lead cannot switch the list.
    private mutating func inspect(_ row:Session, rows:[Session], seen:Date?) {
        pin = row
        pinSeen = seen
        if activeScope(rows) == .team { chosen = lead(rows)?.uid }
    }
    // A row is already under the pointer or keyboard focus, so activating it never scrolls.
    mutating func toggle(_ row:Session, rows:[Session], seen:Date?) {
        let closing = pin?.uid == row.uid
        close()
        if !closing { inspect(row,rows:rows,seen:seen) }
    }
    // The diagram is replaced by the inspector and may never report the pointer leaving.
    mutating func reveal(_ node:Session, rows:[Session], seen:Date?) {
        hover = nil
        close()
        inspect(node,rows:rows,seen:seen)
        // An unlisted target would leave a request that fires whenever its row shows up.
        guard filtered(rows).contains(where:{ $0.uid == node.uid }) else { return }
        serial += 1
        jump = Jump(uid:node.uid,serial:serial)
    }
    mutating func revealBranch(_ node:Session, rows:[Session], seen:Date?) {
        scope = lead(rows) == nil ? .all : .team
        reveal(node,rows:rows,seen:seen)
    }
    // Enter and exit can arrive out of order, so an exit only clears its own target.
    mutating func track(_ uid:String, _ source:Source, inside:Bool) {
        let target = Hover(uid:uid,source:source)
        if inside { hover = target } else if hover == target { hover = nil }
    }
    // Keeps the pin at its last observed state, so a vanished task shows when it was last seen.
    mutating func refresh(_ rows:[Session], at date:Date?) {
        if let pin, let fresh = rows.first(where:{ $0.uid == pin.uid }) {
            self.pin = fresh
            pinSeen = date
        }
        if let hover {
            let visible = hover.source == .row ? filtered(rows) : lead(rows) == nil ? rows : members(rows)
            if !visible.contains(where:{ $0.uid == hover.uid }) { self.hover = nil }
        }
    }
}

@MainActor struct Dashboard: View {
    @ObservedObject var model: Monitor
    let open: (Session) -> Void
    @State private var nav = Navigation()
    // Lives here so a draft survives its row leaving the list.
    @State private var drafts = TaskDrafts()
    @State private var showInfo = false

    private var leads: [Session] { nav.leads(model.rows) }
    private var lead: Session? { nav.lead(model.rows) }
    private var members: [Session] { nav.members(model.rows) }

    private func listed(_ row:Session) -> Bool { model.rows.contains { $0.uid == row.uid } }
    private func toggle(_ row:Session) {
        drafts.prune()
        nav.toggle(row,rows:model.rows,seen:model.refreshed)
    }
    private func reveal(_ node:Session) {
        drafts.prune()
        nav.reveal(node,rows:model.rows,seen:model.refreshed)
    }
    private func revealBranch(_ node:Session) {
        drafts.prune()
        nav.revealBranch(node,rows:model.rows,seen:model.refreshed)
    }
    private func edit(_ row:Session) { drafts.begin(row,name:model.name(row),goal:model.goal(row)) }
    // Return can reach both the text field and the default button; the second call finds no draft.
    private func save(_ id:String) {
        guard let draft = drafts.remove(id) else { return }
        if draft.nameChanged { model.rename(draft.row,to:draft.name) }
        if draft.goalChanged { model.setGoal(draft.row,draft.goal) }
    }
    private func binding(_ draft:TaskDraft) -> Binding<TaskDraft> {
        Binding(get:{ drafts[draft.id] ?? draft }, set:{ drafts.update($0) })
    }
    private func drill(_ row:Session) -> (() -> Void)? {
        guard leads.contains(where: { $0.uid == row.uid }) else { return nil }
        return { nav.showTeam(of:row.uid) }
    }

    init(model: Monitor, open: @escaping (Session) -> Void) {
        self.model = model
        self.open = open
    }

    private var updatedText: String {
        if model.agyUnavailable { return "Antigravity · Refresh failed" }
        if model.summarizing { return "Luna · Summarizing…" }
        if model.enabled && model.summaryFailed {
            let last = model.briefs.values.map { $0.date }.max()
            return last.map { "Retry · Last OK " + $0.formatted(date:.omitted,time:.shortened) } ?? "Luna · Retry pending"
        }
        guard let date = model.refreshed else { return "Reading logs…" }
        return "Updated " + date.formatted(date: .omitted, time: .standard)
    }

    var body: some View {
        HStack(spacing:24) {
            VStack(alignment:.leading,spacing:0) {
                HStack(spacing:7) {
                    Image(nsImage:agentGlyph(waiting:false)).foregroundStyle(Color.accentInk)
                    Text("Agent").font(.system(size:13,weight:.semibold)).foregroundStyle(Color.ink)
                    Spacer()
                    footer
                }.frame(height:28)
                if let draft = drafts.current {
                    Spacer()
                    TaskEditor(draft:binding(draft),listed:listed(draft.row),save:{ save(draft.id) },cancel:{ drafts.remove(draft.id) })
                        .id(draft.id)
                    Spacer()
                } else if let row = nav.inspected(model.rows) {
                    Spacer()
                    Inspector(row:row, model:model, lastSeen:listed(row) ? nil : nav.pinSeen ?? row.updated,
                              back:{ nav.close() }, open:{ if listed(row) { open(row) } },drill:drill(row))
                } else {
                    Hero(rows:model.rows).frame(height:82).padding(.top,10)
                    Spacer()
                    Branches(parent:lead,children:members,hover:nav.hover?.uid,
                             track:{ nav.track($0,.branch,inside:$1) },
                             choose:revealBranch,open:reveal).environmentObject(model)
                    Spacer()
                    ActivityChart(rows:model.rows,now:model.refreshed ?? Date())
                }
            }.frame(width:340)
            VStack(alignment:.leading,spacing:12) {
                header.frame(height:28)
                TaskList(rows:nav.filtered(model.rows),open:toggle,edit:edit,
                         hover:nav.hover?.uid,track:{ nav.track($0,.row,inside:$1) },
                         pinned:nav.pin?.uid,jump:nav.jump,finish:{ nav.finish($0) })
                    .environmentObject(model).id(nav.listID(model.rows))
            }.frame(width:340)
        }.padding(22)
        .frame(width:748,height:514)
        .background(backdrop)
        .onChange(of:model.refreshed) { nav.refresh(model.rows,at:model.refreshed) }
        .onChange(of:lead?.uid,initial:true) { _,uid in
            if let uid { nav.adopt(lead:uid) }
            if CommandLine.arguments.contains("--capture") && CommandLine.arguments.contains("--inspect-test"),let item = members.first { reveal(item) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
        .popover(item: $model.unavailable) { row in
            VStack(alignment: .leading, spacing: 10) {
                Text(row.title).font(.headline).lineLimit(3)
                Text(row.provider.rawValue + " · " + row.phase.label + " · " + row.duration).foregroundStyle(Color.muted)
                Text("移動できるウィンドウがありません。").font(.system(size: 12))
                if let cwd = row.cwd, FileManager.default.fileExists(atPath: cwd) {
                    Button("作業フォルダを表示") {
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: cwd)
                        model.unavailable = nil
                    }
                }
            }.frame(width: 260, alignment: .leading).padding(16).preferredColorScheme(.dark)
        }
    }

    private var backdrop: some View {
        ZStack {
            Color(red: 0.035, green: 0.037, blue: 0.035)
            RadialGradient(colors: [Color.accentInk.opacity(0.095), Color.clear],
                           center: .topLeading, startRadius: 0, endRadius: 340)
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            if nav.scope == .team, let lead {
                Menu {
                    ForEach(leads,id: \.uid) { item in
                        Button(model.name(item)) { nav.showTeam(of:item.uid) }
                    }
                } label: {
                    Text(model.name(lead)).lineLimit(1).font(.system(size:12,weight:.medium))
                }.menuStyle(.borderlessButton).fixedSize(horizontal:false,vertical:true).frame(width:92)
            } else {
                Text("TASKS").font(.system(size:10,weight:.medium)).tracking(1.6).foregroundStyle(Color.muted)
            }
            Spacer()
            HStack(spacing: 2) {
                ForEach(TaskScope.allCases.filter { $0 != .team || lead != nil }) { tab in scopeButton(tab) }
            }
            .fixedSize()
            .padding(2)
            .background(RoundedRectangle(cornerRadius:10).fill(Color.ink.opacity(0.045)))
        }
    }

    private func scopeButton(_ tab: TaskScope) -> some View {
        let selected: Bool = nav.activeScope(model.rows) == tab
        return Button { nav.show(tab) } label: {
            Text(tab == .waiting && model.waiting > 0 ? "Wait (\(model.waiting))" : tab.rawValue)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tab == .waiting && model.waiting > 0 ? Color(red:0.97,green:0.75,blue:0.40) : selected ? Color.ink : Color.muted)
                .padding(.horizontal, 7)
                .frame(height: 22)
                .background(RoundedRectangle(cornerRadius:7).fill(selected ? Color.white.opacity(0.11) : Color.clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Spacer()
            Text(updatedText).font(.system(size: 10.5)).monospacedDigit()
            iconButton("arrow.clockwise", "Refresh") { model.scan() }
                .disabled(model.scanning)

            iconButton("info.circle", "About") { showInfo.toggle() }
                .popover(isPresented: $showInfo, arrowEdge: .top) { info }
        }
        .foregroundStyle(Color.muted)
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12)).frame(width: 20, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private var info: some View {
        VStack(alignment:.leading,spacing:12) {
        Toggle("Luna summaries",isOn:$model.enabled).toggleStyle(.switch)
        Text("初回と変化時（最短5分間隔）に、タスク名・依頼の抜粋・ツール名をCodex CLI経由でGPT-6-Lunaに送信します。利用枠を消費します。").font(.system(size:11)).foregroundStyle(Color.accentInk)
        Text("! の数字は入力・承認待ちの件数です。Team は選択した親の直属メンバー、All はすべてのタスクです。枝や行を選ぶと詳細が開きます。Back で戻り、Open で元の画面に移動します。右クリックで表示名とゴールを編集できます。\n\nClaude Code・Codex・Antigravity のローカルログから状態を推定しています。ログに残らない承認待ちや終了は、反映が遅れたり実際と異なる場合があります。トークン数は直近60秒の出力の目安です。\n\n終了するには、メニューバーのアイコンを右クリックして「Quit Agent」を選びます。")
            .font(.system(size: 12)).lineSpacing(4).foregroundStyle(Color.ink)
            .fixedSize(horizontal: false, vertical: true)
        }.frame(width: 260, alignment: .leading).padding(16).background(Color.black)
    }
}
