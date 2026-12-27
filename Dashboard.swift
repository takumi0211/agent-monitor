import SwiftUI

enum TaskScope: String, CaseIterable, Identifiable {
    case team = "Team", all = "All", live = "Live", waiting = "Waiting"
    var id: String { rawValue }
}

@MainActor struct Dashboard: View {
    @ObservedObject var model: Monitor
    let open: (Session) -> Void
    @State private var scope: TaskScope = .team
    @State private var selected: String?
    @State private var hover: String?
    @State private var jump: String?
    @State private var pin: Session?
    @State private var pinSeen: Date?
    // Lives here so a draft survives its row leaving the list. The last one is on screen.
    @State private var drafts = [TaskDraft]()
    private var inspected: Session? {
        guard let pin else { return nil }
        return model.rows.first { $0.uid == pin.uid } ?? pin
    }
    private func listed(_ row:Session) -> Bool { model.rows.contains { $0.uid == row.uid } }
    private func select(_ node:Session) {
        drafts.removeAll { !$0.changed }
        if pin?.uid == node.uid { pin = nil; jump = nil }
        else { pin = node; pinSeen = model.refreshed; jump = node.uid }
    }
    // Keeps the pin at its last observed state, so a vanished task shows when it was last seen.
    private func trackPin() {
        guard let pin, let fresh = model.rows.first(where:{ $0.uid == pin.uid }) else { return }
        self.pin = fresh
        pinSeen = model.refreshed
    }
    private func edit(_ row:Session) {
        drafts.removeAll { !$0.changed }
        if let i = drafts.firstIndex(where:{ $0.id == row.uid }) {
            let draft = drafts.remove(at:i)
            drafts.append(draft)
        } else { drafts.append(TaskDraft(row:row,name:model.name(row),goal:model.goal(row))) }
    }
    private func save(_ draft:TaskDraft) {
        if draft.nameChanged { model.rename(draft.row,to:draft.name) }
        if draft.goalChanged { model.setGoal(draft.row,draft.goal) }
        discard(draft)
    }
    private func discard(_ draft:TaskDraft) { drafts.removeAll { $0.id == draft.id } }
    private func binding(_ draft:TaskDraft) -> Binding<TaskDraft> {
        Binding(get:{ drafts.first { $0.id == draft.id } ?? draft }, set:{ value in
            if let i = drafts.firstIndex(where:{ $0.id == value.id }) { drafts[i] = value }
        })
    }
    private func drill(_ row:Session) -> (() -> Void)? {
        guard leads.contains(where: { $0.uid == row.uid }) else { return nil }
        return { selected = row.uid; scope = .team; pin = nil; jump = nil; hover = nil }
    }
    private var leads: [Session] {
        let ids = Set(model.rows.compactMap(\.parent))
        return model.rows.filter { ids.contains($0.uid) }
    }
    private var lead: Session? {
        leads.first { $0.uid == selected } ?? leads.first { leader in
            model.rows.contains { $0.parent == leader.uid && $0.attention }
        } ?? leads.first { leader in
            leader.phase == .running || model.rows.contains { $0.parent == leader.uid && $0.phase == .running }
        } ?? leads.first
    }
    private var members: [Session] {
        guard let lead else { return [] }
        return model.rows.filter { $0.parent == lead.uid }
    }
    @State private var showInfo = false

    init(model: Monitor, open: @escaping (Session) -> Void) {
        self.model = model
        self.open = open
    }

    private var filtered: [Session] {
        switch scope {
        case .team: return lead == nil ? model.rows : members
        case .all: return model.rows
        case .live: return model.rows.filter { $0.phase == .running || $0.attention }
        case .waiting: return model.rows.filter { $0.attention }
        }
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
                if let draft = drafts.last {
                    Spacer()
                    TaskEditor(draft:binding(draft),listed:listed(draft.row),save:{ save(drafts.last ?? draft) },cancel:{ discard(draft) })
                        .id(draft.id)
                    Spacer()
                } else if let row = inspected {
                    Spacer()
                    Inspector(row:row, model:model, lastSeen:listed(row) ? nil : pinSeen ?? row.updated,
                              back:{ pin = nil; jump = nil }, open:{ if listed(row) { open(row) } },drill:drill(row))
                } else {
                    Hero(rows:model.rows).frame(height:82).padding(.top,10)
                    Spacer()
                    Branches(parent:lead,children:members,hover:$hover, choose:{ node in
                        scope = lead == nil ? .all : .team
                        select(node)
                    }, open:select).environmentObject(model)
                    Spacer()
                    ActivityChart(rows:model.rows,now:model.refreshed ?? Date())
                }
            }.frame(width:340)
            VStack(alignment:.leading,spacing:12) {
                header.frame(height:28)
                TaskList(rows:filtered,open:select,edit:edit,hover:$hover,jump:jump)
                    .environmentObject(model).id(scope.rawValue + (lead?.uid ?? ""))
            }.frame(width:340)
        }.padding(22)
        .frame(width:748,height:514)
        .background(backdrop)
        .onChange(of:model.refreshed) { trackPin() }
        .onChange(of:lead?.uid,initial:true) { _,uid in
            if let uid { selected = uid }
            if CommandLine.arguments.contains("--capture") && CommandLine.arguments.contains("--inspect-test"),let item = members.first { select(item) }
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
            if scope == .team, let lead {
                Menu {
                    ForEach(leads,id: \.uid) { item in
                        Button(model.name(item)) { selected = item.uid; jump = nil; pin = nil }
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
        let selected: Bool = (lead == nil && scope == .team ? .all : scope) == tab
        return Button { scope = tab; hover = nil; jump = nil; pin = nil } label: {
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
