import SwiftUI

@MainActor struct Dashboard: View {
    @ObservedObject var model: Monitor
    let open: (Session) -> Void
    @State private var nav = Navigation(initialScope: .all)
    // Lives here so a draft survives its row leaving the list.
    @State private var drafts = TaskDrafts()
    @State private var showInfo = false

    private var leads: [Session] { nav.leads(model.treeRows) }
    private var lead: Session? { nav.lead(model.treeRows) }
    private var members: [Session] { nav.members(model.treeRows) }

    private func listed(_ row: Session) -> Bool { model.rows.contains { $0.uid == row.uid } }
    private func toggle(_ row: Session) {
        drafts.prune()
        nav.toggle(row, rows: model.treeRows, seen: model.refreshed)
    }
    private func reveal(_ node: Session) {
        drafts.prune()
        nav.reveal(node, rows: model.treeRows, seen: model.refreshed)
    }
    private func revealBranch(_ node: Session) {
        drafts.prune()
        nav.revealBranch(node, rows: model.treeRows, seen: model.refreshed)
    }
    private func edit(_ row: Session) { drafts.begin(row, name: model.name(row), goal: model.goal(row)) }
    // Return can reach both the text field and the default button; the second call finds no draft.
    private func save(_ id: String) {
        guard let draft = drafts.remove(id) else { return }
        if draft.nameChanged { model.rename(draft.row, to: draft.name) }
        if draft.goalChanged { model.setGoal(draft.row, draft.goal) }
    }
    private func binding(_ draft: TaskDraft) -> Binding<TaskDraft> {
        Binding(get: { drafts[draft.id] ?? draft }, set: { drafts.update($0) })
    }
    private func drill(_ row: Session) -> (() -> Void)? {
        guard leads.contains(where: { $0.uid == row.uid }) else { return nil }
        return { nav.showTeam(of: row.uid) }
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
            return last.map { "Retry · Last OK " + $0.formatted(date: .omitted, time: .shortened) }
                ?? "Luna · Retry pending"
        }
        guard let date = model.refreshed else { return "Reading logs…" }
        return "Updated " + date.formatted(date: .omitted, time: .standard)
    }

    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    Image(nsImage: agentGlyph(waiting: false)).foregroundStyle(Color.accentInk)
                    Text("Agent").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.ink)
                    Spacer()
                    footer
                }.frame(height: 28)
                if let draft = drafts.current {
                    Spacer()
                    TaskEditor(
                        draft: binding(draft), listed: listed(draft.row), save: { save(draft.id) },
                        cancel: { drafts.remove(draft.id) }
                    )
                    .id(draft.id)
                    Spacer()
                } else if let row = nav.inspected(model.rows) {
                    Spacer()
                    Inspector(
                        row: row, model: model, lastSeen: listed(row) ? nil : nav.pinSeen ?? row.updated,
                        back: { nav.close() }, open: { if listed(row) { open(row) } }, drill: drill(row))
                } else {
                    Hero(rows: model.rows, hourly: model.work.hourly).frame(height: 82).padding(.top, 10)
                    Spacer()
                    Branches(
                        parent: nav.diagramLead(model.treeRows), hover: nav.hover?.uid,
                        folded: nav.foldedBranches, fold: { nav.foldBranch($0) },
                        switchTeam: { nav.cycle($0, rows: model.treeRows) },
                        track: { nav.track($0, .branch, inside: $1) },
                        choose: revealBranch, open: reveal
                    ).environmentObject(model)
                    Spacer()
                    ActivityChart(lanes: model.activity, now: model.refreshed ?? Date())
                }
            }.frame(width: 340)
            VStack(alignment: .leading, spacing: 12) {
                header.frame(height: 28)
                TaskList(
                    entries: nav.entries(model.treeRows, context: Set(model.contextRows.map(\.uid))),
                    selected: lead?.uid, fold: { nav.fold($0) }, select: { uid in
                        if nav.activeScope(model.treeRows) == .team { nav.fold(uid) }
                        else { nav.select(uid) }
                    }, open: toggle,
                    edit: edit,
                    hover: nav.hover?.uid, track: { nav.track($0, .row, inside: $1) },
                    pinned: nav.pin?.uid, jump: nav.jump, finish: { nav.finish($0) }
                )
                .environmentObject(model).id(nav.listID(model.treeRows))
            }.frame(width: 340)
        }.padding(22)
            .frame(width: 748, height: 514)
            .background(backdrop)
            .onChange(of: model.refreshed) { nav.refresh(model.treeRows, at: model.refreshed) }
            .onChange(of: lead?.uid, initial: true) { _, uid in
                if let uid { nav.adopt(lead: uid) }
                if CommandLine.arguments.contains("--capture") && CommandLine.arguments.contains("--inspect-test"),
                    let item = members.first
                {
                    reveal(item)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
            .onReceive(model.dismissed) {
                showInfo = false
                nav.dismissTransientState()
            }
            .environment(\.colorScheme, .dark)
            .popover(item: $model.unavailable) { row in
                VStack(alignment: .leading, spacing: 10) {
                    Text(row.title).font(.headline).lineLimit(3)
                    Text(row.provider.rawValue + " · " + row.phase.label + " · " + row.duration).foregroundStyle(
                        Color.muted)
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
            RadialGradient(
                colors: [Color.accentInk.opacity(0.095), Color.clear],
                center: .topLeading, startRadius: 0, endRadius: 340)
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            if nav.activeScope(model.treeRows) == .team, let lead {
                Menu {
                    ForEach(leads, id: \.uid) { item in
                        Button(model.name(item)) { nav.showTeam(of: item.uid) }
                    }
                } label: {
                    Text(model.name(lead)).lineLimit(1).font(.system(size: 12, weight: .medium))
                }.menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true).frame(width: 92)
            } else {
                Text("\(nav.filtered(model.rows).count) TASKS").font(.system(size: 10, weight: .medium)).tracking(
                    1.6
                ).foregroundStyle(Color.muted)
            }
            Spacer()
            HStack(spacing: 2) {
                ForEach(TaskScope.allCases.filter { $0 != .team || lead != nil }) { tab in scopeButton(tab) }
            }
            .fixedSize()
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.ink.opacity(0.045)))
        }
    }

    private func scopeButton(_ tab: TaskScope) -> some View {
        let selected: Bool = nav.activeScope(model.treeRows) == tab
        return Button {
            nav.switchScope(tab, rows: model.treeRows)
        } label: {
            Text(tab == .waiting && model.waiting > 0 ? "Wait (\(model.waiting))" : tab.rawValue)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(
                    tab == .waiting && model.waiting > 0
                        ? Color(red: 0.97, green: 0.75, blue: 0.40) : selected ? Color.ink : Color.muted
                )
                .padding(.horizontal, 7)
                .frame(height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 7).fill(selected ? Color.white.opacity(0.11) : Color.clear)
                )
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
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Luna summaries", isOn: $model.enabled).toggleStyle(.switch)
            if model.enabled {
                HStack {
                    Text(model.summarizing ? "要約中" : model.summaryFailed ? "再試行待ち" : "待機中")
                        .foregroundStyle(Color.ink)
                    if let last = model.briefs.values.map(\.date).max() {
                        Text("最終成功 " + last.formatted(date: .abbreviated, time: .standard))
                            .foregroundStyle(Color.muted)
                    }
                }.font(.system(size: 11)).monospacedDigit()
            }
            Toggle("履歴・目標設定済みのタスク・CLIの依頼も含める", isOn: $model.includeAll)
                .font(.system(size: 11)).disabled(!model.enabled)
            Text(
                "新しい依頼ごと・ツール変更時（最短5分間隔）に、タスク名・依頼の抜粋・ツール名をCodex CLI経由でGPT-6-Lunaに送信します。利用枠を消費します。Token Ledger用に時刻・ID・モデル・トークン数をMacに保存します。"
            ).font(
                .system(size: 11)
            )
            .foregroundStyle(Color.accentInk)
            Text(
                "! の数字は入力・承認待ちの件数です。Team は選択した親とその配下を表示します。親行か矢印を押すと、左の図とは独立して配下を開閉できます。All は実行中・待機中と完了後10分以内のタスクなどです。Activity には過去24時間の稼働を表示します。All では独立したスレッドが Mac の下に並びます。親を選び Team でその配下に絞れます。詳細は ⓘ または子の行から確認できます。Back で戻り、Open で元の画面に移動します。右クリックで表示名とゴールを編集できます。\n\nClaude Code・Codex・Antigravity のローカルログから状態を推定しています。ログに残らない承認待ちや終了は、反映が遅れたり実際と異なる場合があります。出力速度（token/s）は直近60秒の平均です。\n\n終了するには、メニューバーのアイコンを右クリックして「Quit Agent」を選びます。"
            )
            .font(.system(size: 12)).lineSpacing(4).foregroundStyle(Color.ink)
            .fixedSize(horizontal: false, vertical: true)
        }.frame(width: 260, alignment: .leading).padding(16).background(Color.black)
    }
}
