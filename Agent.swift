import SwiftUI
import AppKit

extension Session {
    var uid: String { provider.rawValue + id }
    var attention: Bool { phase == .approval || phase == .waiting }
    var duration: String {
        guard let started else { return "—" }
        let seconds = Int(max(0, (phase == .running || attention ? Date() : updated).timeIntervalSince(started)))
        return seconds >= 3600 ? String(format:"%dh %02dm",seconds/3600,seconds/60%60) : String(format:"%02d:%02d",seconds/60,seconds%60)
    }
}

extension Phase {
    var rank: Int { [Phase.approval,.waiting,.running,.failed,.done,.idle,.unknown].firstIndex(of:self)! }
    var label: String { ["Approval","Waiting","Running","Failed","Done","Idle","Unknown"][rank] }
}

@MainActor final class Monitor: ObservableObject {
    @Published var rows = [Session]()
    @Published var agyUnavailable = false
    @Published var refreshed: Date?
    let launched = Date()
    var attempts = [String:Date]()
    var lunaRetry = Luna.Retry()
    @Published var summarizing = false
    @Published var summaryFailed = false
    @Published var enabled = UserDefaults.standard.object(forKey:"lunaOn") as? Bool ?? false {
        didSet { UserDefaults.standard.set(enabled,forKey:"lunaOn") }
    }
    @Published var briefs = (try? JSONDecoder().decode([String:Brief].self, from:UserDefaults.standard.data(forKey:"lunaCache") ?? Data())) ?? [:]
    func name(_ row:Session) -> String {
        if let custom = names[row.uid] { return custom }
        if let title = validBrief(row)?.name, !title.isEmpty { return title }
        return row.title
    }
    @Published var goals = UserDefaults.standard.dictionary(forKey:"sessionGoals") as? [String:String] ?? [:]
    func goal(_ row:Session) -> String { goals[row.uid] ?? row.goal ?? validBrief(row)?.goal ?? "" }
    func setGoal(_ row: Session, _ text:String) {
        let value = String(text.trimmingCharacters(in:.whitespacesAndNewlines).prefix(140))
        goals[row.uid] = value.isEmpty ? nil : value
        UserDefaults.standard.set(goals,forKey:"sessionGoals")
    }
    @Published var names = UserDefaults.standard.dictionary(forKey:"sessionNames") as? [String:String] ?? [:]
    func rename(_ row:Session, to value:String) {
        let title = String(value.trimmingCharacters(in:.whitespacesAndNewlines).prefix(90))
        names[row.uid] = title.isEmpty ? nil : title
        UserDefaults.standard.set(names,forKey:"sessionNames")
    }
    @Published var unavailable: Session?
    @Published var scanning = false
    var changed: () -> Void = {}
    var running: Int { rows.filter { $0.phase == .running }.count }
    var waiting: Int { rows.filter(\.attention).count }
    func scan() {
        guard !scanning else { return }
        scanning = true
        DispatchQueue.global(qos:.utility).async {
            let now = Date()
            let agy = scanAgy(now:now)
            var all = readClaude(now: now) + readCodex(now: now) + agy.rows
            let links = UserDefaults.standard.dictionary(forKey:"delegatedSessions") as? [String:String] ?? [:]
            for i in all.indices where all[i].parent == nil { all[i].parent = links[all[i].uid] }
            all = mergeReports(all,now:now)
            var seen = Set<String>()
            let unique = all.sorted { $0.updated > $1.updated }.filter { seen.insert($0.uid).inserted }
            let sorted = unique.sorted {
                let a = min($0.phase.rank, 3), b = min($1.phase.rank, 3)
                if a != b { return a < b }
                if a < 3 { return ($0.started ?? $0.updated) < ($1.started ?? $1.updated) }
                return $0.updated > $1.updated
            }
            DispatchQueue.main.async {
                if self.rows != sorted { self.rows = sorted }
                self.agyUnavailable = !agy.failed.isEmpty
                self.refreshed = now
                self.scanning = false
                self.changed()
                self.summarizeIfNeeded()
            }
        }
    }
}

#if !TESTING
@main @MainActor final class Agent: NSObject, NSApplicationDelegate {
    let model = Monitor()
    let panel = NSPopover()
    var item: NSStatusItem!
    var timer: Timer?
    var previousAlert = false
    var capture = false

    static func main() {
        let app = NSApplication.shared
        let delegate = Agent()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        capture = CommandLine.arguments.contains("--capture")
        item = NSStatusBar.system.statusItem(withLength: 52)
        if let button = item.button {
            button.imagePosition = .imageLeading
            button.image = agentGlyph(waiting:false)
            button.title = " –"
            button.target = self
            button.action = #selector(toggle)
            button.sendAction(on:[.leftMouseUp, .rightMouseUp])
        }
        let host = NSHostingController(rootView: Dashboard(model:model, open:focus))
        host.sizingOptions = []
        host.view.frame = NSRect(x:0,y:0,width:748,height:514)
        panel.contentViewController = host
        panel.contentSize = host.view.frame.size
        panel.behavior = .transient
        panel.animates = false
        if capture {
            model.rows = sampleTeam()
            model.refreshed = Date()
            update()
            return
        }
        model.changed = { [weak self] in self?.update() }
        model.scan()
        timer = Timer.scheduledTimer(withTimeInterval:5, repeats:true) { [weak self] _ in
            Task { @MainActor in self?.model.scan() }
        }
    }

    func update() {
        let alert = model.waiting > 0
        let button = item.button
        button?.title = " " + String(alert ? model.waiting : model.running)
        if alert != previousAlert { button?.image = agentGlyph(waiting:alert); previousAlert = alert }
        button?.toolTip = "Agent · \(model.running) running · \(model.waiting) waiting"
        if capture {
            print("running",model.running,"waiting",model.waiting)
            for p in Provider.allCases {
                print(p.rawValue,model.rows.filter{$0.provider == p}.map{$0.phase.rawValue}.prefix(8))
            }
            show()
            DispatchQueue.main.asyncAfter(deadline:.now()+0.55) {
                let v = self.panel.contentViewController!.view
                if let rep = v.bitmapImageRepForCachingDisplay(in:v.bounds) {
                    v.cacheDisplay(in:v.bounds,to:rep)
                    try? rep.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:"preview.png"))
                }
                NSApp.terminate(nil)
            }
        }
    }

    func show() {
        guard let b = item.button, !panel.isShown else { return }
        panel.show(relativeTo:b.bounds,of:b,preferredEdge:.minY)
    }
    @objc func toggle() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            panel.close()
            let menu = NSMenu()
            let luna = menu.addItem(withTitle:"Luna summaries",action:#selector(toggleLuna),keyEquivalent:"")
            luna.target = self
            luna.state = model.enabled ? .on : .off
            menu.addItem(.separator())
            let quit = menu.addItem(withTitle:"Quit Agent",action:#selector(stop),keyEquivalent:"q")
            quit.target = self
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
        } else if panel.isShown { panel.close() }
        else { show(); model.scan() }
    }
    @objc func toggleLuna() {
        if !model.enabled {
            let alert = NSAlert()
            alert.messageText = "Luna summaries を有効にしますか？"
            alert.informativeText = "タスク名・依頼の抜粋・ツール名を Codex CLI 経由で GPT-6-Luna に送信します。機密情報が含まれる場合があります。利用枠を消費します。"
            alert.addButton(withTitle:"有効にする")
            alert.addButton(withTitle:"キャンセル")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        model.enabled.toggle()
        model.summarizeIfNeeded()
    }
    @objc func stop() { NSApp.terminate(nil) }
    func applicationShouldHandleReopen(_ sender:NSApplication, hasVisibleWindows flag:Bool) -> Bool { show(); return true }

    func focus(_ row:Session) {
        guard let row = model.rows.first(where: { $0.uid == row.uid }) else { return }
        if focusSession(row) {
            panel.close()
        } else {
            model.unavailable = row
        }
    }
}
#endif
