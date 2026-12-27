import AppKit
import ApplicationServices
import Darwin

@MainActor func focusSession(_ row: Session) -> Bool {
    if row.cli {
        guard let pid = row.pid, let app = terminalApp(for: pid) else { return false }
        return bringForward(app, title: row.title)
    }
    if row.provider == .codex, UUID(uuidString: row.id) != nil,
       let url = URL(string: "codex://threads/" + row.id),
       NSWorkspace.shared.open(url) {
        return true
    }
    let bundle: String = row.provider == .agy ? "com.google.antigravity" : row.provider == .codex ? "com.openai.codex" : "com.anthropic.claudefordesktop"
    let running: [NSRunningApplication] = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
    if let app = running.first(where: { !$0.isTerminated }) {
        return bringForward(app, title: row.title)
    }
    guard row.provider == .claude || row.provider == .agy,
          let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return false }
    let config = NSWorkspace.OpenConfiguration()
    config.activates = true
    NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
    return true
}

@MainActor private func terminalApp(for start: Int32) -> NSRunningApplication? {
    var pid: Int32 = start
    for _ in 0..<16 {
        guard pid > 1 else { return nil }
        if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular {
            return app
        }
        guard let parent = parentPID(pid), parent != pid else { return nil }
        pid = parent
    }
    return nil
}

// sysctl also reads root-owned processes such as Terminal's "login".
private func parentPID(_ pid: Int32) -> Int32? {
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    var info = kinfo_proc()
    var size: Int = MemoryLayout<kinfo_proc>.stride
    let result: Int32 = sysctl(&mib, 4, &info, &size, nil, 0)
    guard result == 0, size > 0 else { return nil }
    return info.kp_eproc.e_ppid
}

@MainActor private func bringForward(_ app: NSRunningApplication, title: String) -> Bool {
    if app.isHidden { _ = app.unhide() }
    let raised: Bool = raiseWindow(pid: app.processIdentifier, title: title)
    NSApp.yieldActivation(to: app)
    let activated: Bool = app.activate(from: NSRunningApplication.current, options: [])
    return activated || app.activate(options: []) || raised
}

@MainActor private func raiseWindow(pid: Int32, title: String) -> Bool {
    let wanted: String = normalized(title)
    guard !wanted.isEmpty, AXIsProcessTrusted() else { return false }
    let element: AXUIElement = AXUIElementCreateApplication(pid)
    _ = AXUIElementSetMessagingTimeout(element, 0.5)
    guard let windows = attribute(element, kAXWindowsAttribute) as? [AXUIElement] else { return false }
    let titles: [String] = windows.map { window in
        normalized((attribute(window, kAXTitleAttribute) as? String) ?? "")
    }
    var matches: [Int] = titles.indices.filter { titles[$0] == wanted }
    if matches.isEmpty, wanted.count >= 4 {
        matches = titles.indices.filter { titles[$0].contains(wanted) }
    }
    guard matches.count == 1 else { return false }
    let window: AXUIElement = windows[matches[0]]
    _ = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    _ = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
    return AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
}

private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    let error: AXError = AXUIElementCopyAttributeValue(element, name as CFString, &value)
    return error == .success ? value : nil
}

private func normalized(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
}
