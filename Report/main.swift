import Foundation

let usage = """
    Usage: agent-report --provider codex|claude|agy --id UUID [options]
      --id UUID              Defaults to CODEX_THREAD_ID for Codex.
      --parent PROVIDER:UUID Link a parent session, e.g. codex:UUID.
      --name STR  --goal STR  --tool STR  --reason STR
      --state running|waiting|approval|done|failed|idle
      --help

    Only specified fields change. An empty string clears a field except state.
    Setting state clears the previous reason. The done, failed and idle states also
    clear the previous tool. State, tool and reason expire independently after 120s.
    """

func fail(_ message: String, _ code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("agent-report: \(message)\n".utf8))
    exit(code)
}
func posixFail(_ what: String) -> Never { fail("\(what): \(String(cString: strerror(errno)))") }

func normalizedUUID(_ text: String, _ label: String) -> String {
    guard let uuid = UUID(uuidString: text) else { fail("\(label) must be a UUID", 64) }
    return uuid.uuidString.lowercased()
}

let providers: Set<String> = ["codex", "claude", "agy"]
let states: Set<String> = ["running", "waiting", "approval", "done", "failed", "idle"]
let fields = ["parent", "name", "goal", "tool", "state", "reason"]
let options = Set((["provider", "id"] + fields).map { "--" + $0 })

var args = Array(CommandLine.arguments.dropFirst())
if args.isEmpty || args == ["--help"] || args == ["-h"] {
    print(usage)
    exit(args.isEmpty ? 64 : 0)
}
var input: [String: String] = [:]
while !args.isEmpty {
    let option = args.removeFirst()
    if option == "--help" || option == "-h" {
        print(usage)
        exit(0)
    }
    guard options.contains(option) else { fail("Unknown option: \(option)", 64) }
    guard let raw = args.first, !options.contains(raw), raw != "--help" else {
        fail("\(option) requires a value", 64)
    }
    args.removeFirst()
    let key = String(option.dropFirst(2))
    guard input[key] == nil else { fail("\(option) was specified twice", 64) }
    guard raw.utf8.count <= 4096 else { fail("\(option) exceeds the 4096-byte limit", 64) }
    input[key] = raw.components(separatedBy: .controlCharacters).joined(separator: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

guard let provider = input["provider"], providers.contains(provider) else {
    fail("Expected --provider codex, claude or agy", 64)
}
let environmentID = provider == "codex" ? ProcessInfo.processInfo.environment["CODEX_THREAD_ID"] : nil
guard let rawID = input["id"] ?? environmentID else { fail("Missing --id", 64) }
let id = normalizedUUID(rawID, "--id")
if let state = input["state"], !states.contains(state) { fail("Invalid --state: \(state)", 64) }
if let parent = input["parent"], !parent.isEmpty {
    let parts = parent.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 2, providers.contains(parts[0]) else { fail("Expected --parent provider:UUID", 64) }
    let value = parts[0] + ":" + normalizedUUID(parts[1], "--parent")
    guard value != "\(provider):\(id)" else { fail("A session cannot be its own parent", 64) }
    input["parent"] = value
}
guard fields.contains(where: { input[$0] != nil }) else { fail("Specify at least one field to update", 64) }

umask(0o077)
guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
else { fail("Cannot locate Application Support") }
do { try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true) } catch {
    fail(error.localizedDescription)
}
let agent = support.appendingPathComponent("Agent")
let reports = agent.appendingPathComponent("Reports")
for path in [agent.path, reports.path] {
    if mkdir(path, 0o700) != 0 && errno != EEXIST { posixFail(path) }
    var info = stat()
    guard lstat(path, &info) == 0 else { posixFail(path) }
    guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else { fail("Unsafe directory: \(path)") }
    guard chmod(path, 0o700) == 0 else { posixFail(path) }
}

// Hold one lock across the entire read-modify-write operation.
let lock = open(reports.appendingPathComponent(".lock").path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
guard lock >= 0 else { posixFail("Lock") }
while flock(lock, LOCK_EX) != 0 { if errno != EINTR { posixFail("Lock") } }

let target = reports.appendingPathComponent("\(provider)-\(id).json")
var old: [String: Any] = [:]
var info = stat()
if lstat(target.path, &info) == 0 {
    guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid() else { fail("Unsafe file: \(target.path)") }
    guard let data = try? Data(contentsOf: target) else { fail("Cannot read: \(target.path)") }
    old = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
} else if errno != ENOENT {
    posixFail(target.path)
}
if let state = input["state"] {
    old["reason"] = nil
    if ["done", "failed", "idle"].contains(state) { old["tool"] = nil }
}
var report: [String: Any] = ["provider": provider, "id": id]
for key in fields { if let value = input[key] ?? (old[key] as? String), !value.isEmpty { report[key] = value } }
// Omitted fields keep their own expiry times.
let now = Date().timeIntervalSince1970
func pastTime(_ value: Any?) -> Double? {
    guard let time = value as? Double, time >= 0, time <= now else { return nil }
    return time
}
var times: [String: Double] = [:]
for key in ["state", "tool", "reason"] where report[key] != nil {
    // Legacy reports have one timestamp shared by all fields.
    let time = input[key] != nil ? now : pastTime(old[key + "Updated"]) ?? pastTime(old["updated"]) ?? 0
    times[key] = time
    report[key + "Updated"] = time
}
// Older readers use whole seconds and must not revive an old state.
report["updated"] = Int(times["state"] ?? times.values.max() ?? now)

let temporary = reports.appendingPathComponent(".\(UUID().uuidString).tmp")
do {
    let data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
    try data.write(to: temporary, options: .withoutOverwriting)
    guard chmod(temporary.path, 0o600) == 0, rename(temporary.path, target.path) == 0 else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
} catch {
    unlink(temporary.path)
    fail("Cannot save: \(error.localizedDescription)")
}
