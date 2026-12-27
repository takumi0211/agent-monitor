import Darwin
import Foundation

let usage = """
    Usage: agent-run (--from codex|claude|agy | --parent provider:UUID) CHILD [options]
      agent-run --identify codex|claude|agy
      claude -p ...          fresh session, accepts an optional --session-id
      agy -p ...             JSON output
      codex exec ...         JSON event stream
    """
func fail(_ message: String, _ code: Int32 = 64) -> Never {
    FileHandle.standardError.write(Data(("agent-run: " + message + "\n").utf8))
    exit(code)
}
var args = Array(CommandLine.arguments.dropFirst())
if args == ["--help"] {
    print(usage)
    exit(0)
}
if args.count == 2, args[0] == "--identify" {
    guard let key = Parent.resolve(args[1]) else { fail("No verified session") }
    print(key)
    exit(0)
}
guard args.count >= 4, ["--from", "--parent"].contains(args[0]) else { fail(usage) }
guard let parent = args[0] == "--from" ? Parent.resolve(args[1]) : Parent.valid(args[1]) else {
    fail("Cannot verify launch session. Pass --parent provider:UUID explicitly.")
}
let provider = args[2]
args.removeFirst(3)
guard let executable = Bundle.main.executableURL else { fail("Cannot locate executable", 69) }
let reporter = executable.resolvingSymlinksInPath()
    .deletingLastPathComponent().appendingPathComponent("agent-report")
func link(_ id: String) -> Bool {
    guard UUID(uuidString: id) != nil else { return false }
    let tool = Process()
    tool.executableURL = reporter
    tool.arguments = ["--provider", provider, "--id", id, "--parent", parent]
    do { try tool.run() } catch { return false }
    tool.waitUntilExit()
    return tool.terminationStatus == 0
}
func option(_ name: String) -> String? {
    if let index = args.firstIndex(of: name) {
        guard index + 1 < args.count else { fail("Missing value for " + name) }
        return args[index + 1]
    }
    return args.first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) }
}
let printing = args.contains("-p") || args.contains("--print")
var linked = false
switch provider {
case "claude" where printing:
    guard
        !args.contains(where: {
            ["-c", "--continue", "-r", "--resume", "--fork-session"].contains($0) || $0.hasPrefix("--resume=")
        })
    else { fail("Use a fresh Claude session.") }
    let existing = option("--session-id")
    let id = existing ?? UUID().uuidString.lowercased()
    if existing == nil { args.insert(contentsOf: ["--session-id", id], at: 0) }
    guard link(id) else { fail("Could not register Claude session", 74) }
    linked = true
case "agy" where printing:
    guard !args.contains("-c"), !args.contains("--continue"), option("--conversation") == nil else {
        fail("Use a fresh Antigravity conversation.")
    }
    if let format = option("--output-format") {
        guard format == "json" else { fail("Expected JSON output") }
    } else {
        args.insert(contentsOf: ["--output-format", "json"], at: 0)
    }
case "codex" where args.first == "exec":
    guard !args.contains("resume") else { fail("Use a fresh Codex thread.") }
    if !args.contains("--json") { args.insert("--json", at: 1) }
default: fail(usage)
}
let child = Process()
child.executableURL = URL(fileURLWithPath: "/usr/bin/env")
child.arguments = [provider] + args
// The durable report owns this edge. Do not infer a grandparent from inherited CLI variables.
var environment = ProcessInfo.processInfo.environment
environment["CODEX_THREAD_ID"] = nil
environment["CLAUDE_CODE_SESSION_ID"] = nil
child.environment = environment
let pipe = Pipe()
if !linked { child.standardOutput = pipe }
do { try child.run() } catch { fail("Could not start " + provider, 69) }
let handlers = relaySignals(to: child)
if !linked {
    var output = SessionOutput(provider)
    let stream = pipe.fileHandleForReading
    var descriptor = pollfd(fd: stream.fileDescriptor, events: Int16(POLLIN), revents: 0)
    while true {
        if provider == "agy", !linked, child.isRunning {
            if let id = Presence.conversation(child.processIdentifier) {
                linked = link(id)
            } else if poll(&descriptor, 1, 250) == 0 {
                continue
            }
        }
        let chunk = stream.availableData
        if chunk.isEmpty { break }
        FileHandle.standardOutput.write(chunk)
        if !linked, let id = output.receive(chunk) { linked = link(id) }
    }
    if !linked, let id = output.receive(Data(), end: true) { linked = link(id) }
}
child.waitUntilExit()
handlers.forEach { $0.cancel() }
if !linked {
    FileHandle.standardError.write(
        Data("agent-run: No confirmed child link. Do not rerun a completed task.\n".utf8))
}
exit(child.terminationReason == .uncaughtSignal ? 128 + child.terminationStatus : child.terminationStatus)
