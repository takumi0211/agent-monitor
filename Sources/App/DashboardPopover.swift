import AppKit

/// Keep a single hosting controller so window changes never discard drafts or folds.
@MainActor final class DashboardPopover: NSObject, NSPopoverDelegate {
    let panel = NSPopover()
    private let host: NSViewController
    private weak var anchor: NSView?
    private var display: NSScreen?
    var onClose: () -> Void = {}

    init(host: NSViewController) {
        self.host = host
        super.init()
        panel.delegate = self
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.animates = false
        panel.behavior = .transient
        panel.contentViewController = host
        panel.contentSize = host.view.frame.size
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.screensDidSleepNotification] {
            workspace.addObserver(self, selector: #selector(dismiss(_:)), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(displaysChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func show(at button: NSView) {
        guard let screen = button.window?.screen else { return }
        if panel.isShown {
            guard display != screen || anchor !== button else { return }
            panel.close()
        }
        anchor = button
        display = screen
        host.view.layoutSubtreeIfNeeded()
        panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func toggle(at button: NSView) {
        if panel.isShown && anchor === button && display == button.window?.screen {
            panel.close()
        } else {
            show(at: button)
        }
    }

    @objc private func dismiss(_ note: Notification) {
        if panel.isShown { panel.close() }
    }

    @objc private func displaysChanged(_ note: Notification) {
        guard panel.isShown else { return }
        guard let display, let current = anchor?.window?.screen, display == current,
            let window = host.view.window, current.frame.contains(window.frame)
        else {
            panel.close()
            return
        }
    }

    func popoverDidClose(_ notification: Notification) {
        anchor = nil
        display = nil
        onClose()
    }
}
