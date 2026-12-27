import AppKit
import SwiftUI

#if !TESTING
    @main @MainActor final class Agent: NSObject, NSApplicationDelegate {
        let model = Monitor()
        var dashboard: DashboardPopover!
        var panel: NSPopover { dashboard.panel }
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
                button.image = agentGlyph(waiting: false)
                button.title = " –"
                button.target = self
                button.action = #selector(toggle)
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            }
            let host = NSHostingController(rootView: Dashboard(model: model, open: focus))
            host.sizingOptions = []
            host.view.frame = NSRect(x: 0, y: 0, width: 748, height: 514)
            dashboard = DashboardPopover(host: host)
            dashboard.onClose = { [weak self] in
                self?.model.unavailable = nil
                self?.model.dismissed.send()
            }
            if capture {
                model.apply(SessionSnapshot(date: Date(), rows: sampleTeam(), agyUnavailable: false))
                model.work.hourly = 12.84
                for (i, row) in model.rows.enumerated() {
                    model.work.rows[row.uid] = WorkRow(
                        id: row.uid, parent: row.parent, title: row.title, project: "Orchard", summary: "",
                        model: row.displayModel, start: row.started ?? row.updated, end: row.updated,
                        status: row.phase.rawValue)
                    model.work.charges.append(
                        Charge(
                            id: row.uid, day: "", model: row.displayModel, amount: Double(i + 1) * 0.34,
                            estimated: row.provider == .codex))
                }
                model.costMode = CommandLine.arguments.contains("--cost-test")
                update()
                return
            }
            model.changed = { [weak self] in self?.update() }
            model.scan()
            timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.model.scan() }
            }
        }

        func update() {
            let alert = model.waiting > 0
            let button = item.button
            let title = " " + String(alert ? model.waiting : model.running)
            if button?.title != title { button?.title = title }
            if alert != previousAlert {
                button?.image = agentGlyph(waiting: alert)
                previousAlert = alert
            }
            let counts = Dictionary(
                grouping: model.rows.filter { $0.phase == .running || $0.attention },
                by: \.displayModel)
            let summary = "Agent · \(model.running) running · \(model.waiting) waiting"
            button?.toolTip =
                ([summary]
                + counts.keys.sorted().map { key in
                    let rows = counts[key] ?? []
                    return "\(key) · \(rows.count) active"
                }).joined(separator: "\n")
            if capture {
                print("running", model.running, "waiting", model.waiting)
                for p in Provider.allCases {
                    print(p.rawValue, model.rows.filter { $0.provider == p }.map { $0.phase.rawValue }.prefix(8))
                }
                show()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                    let v = self.panel.contentViewController!.view
                    if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                        v.cacheDisplay(in: v.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(
                            to: URL(fileURLWithPath: "preview.png"))
                    }
                    NSApp.terminate(nil)
                }
            }
        }

        func show() {
            if let button = item.button { dashboard.show(at: button) }
        }
        @objc func toggle() {
            if NSApp.currentEvent?.type == .rightMouseUp {
                panel.close()
                let menu = NSMenu()
                let luna = menu.addItem(
                    withTitle: "Luna summaries", action: #selector(toggleLuna), keyEquivalent: "")
                luna.target = self
                luna.state = model.enabled ? .on : .off
                menu.addItem(.separator())
                let quit = menu.addItem(withTitle: "Quit Agent", action: #selector(stop), keyEquivalent: "q")
                quit.target = self
                item.menu = menu
                item.button?.performClick(nil)
                item.menu = nil
            } else if let button = item.button {
                dashboard.toggle(at: button)
                if panel.isShown && Date().timeIntervalSince(model.refreshed ?? .distantPast) >= 5 {
                    model.scan()
                }
            }
        }
        @objc func toggleLuna() {
            if !model.enabled {
                let alert = NSAlert()
                alert.messageText = "Luna summaries を有効にしますか？"
                alert.informativeText =
                    "タスク名・依頼の抜粋・ツール名を Codex CLI 経由で GPT-6-Luna に送信します。機密情報が含まれる場合があります。利用枠を消費します。"
                if model.includeAll { alert.informativeText += "\n保存済みの設定で、履歴・目標設定済みのタスク・CLIの依頼も送信対象に含まれます。" }
                alert.addButton(withTitle: "有効にする")
                alert.addButton(withTitle: "キャンセル")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
            }
            model.enabled.toggle()
            model.summarizeIfNeeded()
        }
        @objc func stop() { NSApp.terminate(nil) }
        func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
            show()
            return true
        }

        func focus(_ row: Session) {
            guard let row = model.rows.first(where: { $0.uid == row.uid }) else { return }
            if focusSession(row.focusTarget(in: model.routingRows)) {
                panel.close()
            } else {
                model.unavailable = row
            }
        }
    }
#endif
