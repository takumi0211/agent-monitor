import AppKit
import SwiftUI

@MainActor enum WindowChecks {
    static func pause(_ n: Double = 0.35) {
        let stop = Date().addingTimeInterval(n)
        while Date() < stop {
            if let event = NSApp.nextEvent(matching: .any, until: stop, inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
            NSApp.updateWindows()
        }
    }

    static func childViews(_ root: NSView) -> [NSView] {
        [root] + root.subviews.flatMap(childViews)
    }

    static func click(_ win: NSWindow, _ point: NSPoint) {
        for type in [NSEvent.EventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            NSApp.postEvent(event, atStart: false)
        }
        pause(0.5)
    }

    static func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let suite = "QA-" + UUID().uuidString
        let settings = UserDefaults(suiteName: suite)!
        defer { settings.removePersistentDomain(forName: suite) }
        let model = Monitor(settings: settings)
        let date = Date()
        let leader = sampleTeam()[0]
        model.rows =
            [leader]
            + (1...13).map { n in
                Session(
                    id: "test-\(n)", provider: .codex, title: "Child \(n)", phase: .running,
                    started: date.addingTimeInterval(Double(n - 60)), updated: date,
                    parent: leader.uid, goal: "Target \(n)")
            }
        model.refreshed = date
        var opened: [String] = []
        let host = NSHostingView(rootView: Dashboard(model: model, open: { opened.append($0.id) }))
        let window = NSWindow(
            contentRect: NSRect(x: 120, y: 180, width: 748, height: 514),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Agent QA • Fictional sessions"
        window.contentView = host
        window.acceptsMouseMovedEvents = true
        window.makeKeyAndOrderFront(nil)
        pause(0.65)
        func capture(_ name: String) {
            let image = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: image)
            try! image.representation(using: .png, properties: [:])!.write(
                to: URL(fileURLWithPath: "build/qa-" + name + ".png"))
            print(name, childViews(host).compactMap { ($0 as? NSScrollView)?.contentView.bounds.origin.y })
        }
        func scrollY() -> CGFloat {
            childViews(host).compactMap { ($0 as? NSScrollView)?.contentView.bounds.origin.y }.max() ?? 0
        }
        // Coordinates in the fixed 748 x 514 panel. Events stay inside this test process.
        capture("before")
        precondition(scrollY() == 0)
        click(window, NSPoint(x: 219, y: 514 - 235))
        capture("diagram-folded")
        click(window, NSPoint(x: 219, y: 514 - 235))
        // Collapse the parent. Its diagram must stay interactive and reveal nested rows.
        click(window, NSPoint(x: 399, y: 514 - 97))
        capture("folded")
        precondition(scrollY() == 0)
        click(window, NSPoint(x: 335, y: 514 - 275))
        capture("after")
        precondition(scrollY() > 400, "The last branch did not reveal its offscreen row")
        click(window, NSPoint(x: 335, y: 514 - 74))
        precondition(opened == ["test-13"], "Open must target the selected task")
        model.rows.removeLast()
        model.refreshed = Date()
        pause()
        capture("gone")
        click(window, NSPoint(x: 335, y: 514 - 74))
        precondition(opened == ["test-13"], "Open must be disabled for vanished tasks")
        click(window, NSPoint(x: 43, y: 514 - 74))
        pause()
        capture("back")
        let desktop = Session(
            id: "desktop", provider: .agy, title: "Independent desktop thread", phase: .running, updated: date)
        model.rows =
            [leader, desktop]
            + model.rows.dropFirst().map { task in
                var finished = task
                finished.phase = .done
                return finished
            }
        model.refreshed = Date()
        pause()
        capture("multi")
        click(window, NSPoint(x: 22 + 157 + 11, y: 514 - 241))
        capture("multi-fold")
        // After folding, both independent roots remain. Inspect the right-hand desktop node.
        click(window, NSPoint(x: 232, y: 514 - 230))
        capture("desktop")
        click(window, NSPoint(x: 335, y: 514 - 74))
        precondition(opened.last == desktop.id, "The independent desktop thread must be selectable")
        window.orderOut(nil)
        popoverChecks()
        print("AppKit branch click / scroll / Open / missing task OK")
    }

    private static func popoverChecks() {
        let host = NSViewController()
        host.view = NSView(frame: NSRect(x: 0, y: 0, width: 748, height: 514))
        let presenter = DashboardPopover(host: host)
        let screens = NSScreen.screens.filter { $0.frame.width >= 800 && $0.frame.height >= 640 }
        let anchors = screens.map { screen in
            let frame = NSRect(x: screen.frame.midX, y: screen.frame.maxY - 72, width: 52, height: 24)
            let panel = NSPanel(
                contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.orderFrontRegardless()
            return panel
        }
        defer { anchors.forEach { $0.orderOut(nil) } }
        pause(0.1)
        for (screen, window) in zip(screens, anchors) {
            let anchor = window.contentView!
            presenter.toggle(at: anchor)
            pause(0.1)
            precondition(presenter.panel.isShown && host.view.window?.screen == screen)
            presenter.toggle(at: anchor)
            pause(0.1)
            precondition(!presenter.panel.isShown)
            presenter.show(at: anchor)
            pause(0.1)
        }
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        pause(0.1)
        precondition(!presenter.panel.isShown)
        print("Popover open, close, re-anchor and simulated Space change OK on", screens.count, "displays")
    }
}
