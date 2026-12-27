import Foundation

let usage = """
使い方: agent-report --provider codex|claude|agy --id UUID [オプション]
  --id UUID              codex は省略時に環境変数 CODEX_THREAD_ID を使用
  --parent PROVIDER:UUID 親セッション (例 codex:UUID)
  --name STR  --goal STR  --tool STR  --reason STR
  --state running|waiting|approval|done|failed|idle
  --help
指定した項目だけを更新します。空文字 "" はその項目を消去します (state は不可)。
state を指定すると以前の reason は消え、done|failed|idle では以前の tool も消えます。
state、tool、reason は個別に最大120秒有効です。一つを更新しても他の期限は延びません。
"""

func fail(_ message: String, _ code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("agent-report: \(message)\n".utf8))
    exit(code)
}
func posixFail(_ what: String) -> Never { fail("\(what): \(String(cString: strerror(errno)))") }

func normalizedUUID(_ text: String, _ label: String) -> String {
    guard let uuid = UUID(uuidString: text) else { fail("\(label) はUUIDで指定してください", 64) }
    return uuid.uuidString.lowercased()
}

let providers: Set<String> = ["codex", "claude", "agy"]
let states: Set<String> = ["running", "waiting", "approval", "done", "failed", "idle"]
let fields = ["parent", "name", "goal", "tool", "state", "reason"]
let options = Set((["provider", "id"] + fields).map { "--" + $0 })

var args = Array(CommandLine.arguments.dropFirst())
if args.isEmpty || args == ["--help"] || args == ["-h"] { print(usage); exit(args.isEmpty ? 64 : 0) }
var input: [String: String] = [:]
while !args.isEmpty {
    let option = args.removeFirst()
    if option == "--help" || option == "-h" { print(usage); exit(0) }
    guard options.contains(option) else { fail("不明な引数: \(option)", 64) }
    guard let raw = args.first, !options.contains(raw), raw != "--help" else { fail("\(option) に値が必要です", 64) }
    args.removeFirst()
    let key = String(option.dropFirst(2))
    guard input[key] == nil else { fail("\(option) が重複しています", 64) }
    guard raw.utf8.count <= 4096 else { fail("\(option) が長すぎます (最大4096バイト)", 64) }
    input[key] = raw.components(separatedBy: .controlCharacters).joined(separator: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

guard let provider = input["provider"], providers.contains(provider) else {
    fail("--provider は codex、claude または agy を指定してください", 64)
}
let environmentID = provider == "codex" ? ProcessInfo.processInfo.environment["CODEX_THREAD_ID"] : nil
guard let rawID = input["id"] ?? environmentID else { fail("--id が必要です", 64) }
let id = normalizedUUID(rawID, "--id")
if let state = input["state"], !states.contains(state) { fail("--state が不正です: \(state)", 64) }
if let parent = input["parent"], !parent.isEmpty {
    let parts = parent.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 2, providers.contains(parts[0]) else { fail("--parent は provider:UUID です", 64) }
    let value = parts[0] + ":" + normalizedUUID(parts[1], "--parent")
    guard value != "\(provider):\(id)" else { fail("自分自身を親にはできません", 64) }
    input["parent"] = value
}
guard fields.contains(where: { input[$0] != nil }) else { fail("更新する項目がありません", 64) }

umask(0o077)
guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
else { fail("Application Support が見つかりません") }
do { try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true) }
catch { fail(error.localizedDescription) }
let agent = support.appendingPathComponent("Agent")
let reports = agent.appendingPathComponent("Reports")
for path in [agent.path, reports.path] {
    if mkdir(path, 0o700) != 0 && errno != EEXIST { posixFail(path) }
    var info = stat()
    guard lstat(path, &info) == 0 else { posixFail(path) }
    guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else { fail("安全でない保存先: \(path)") }
    guard chmod(path, 0o700) == 0 else { posixFail(path) }
}

// 読み込みから置換までを排他し、並行更新で古い値が書き戻されるのを防ぐ。
let lock = open(reports.appendingPathComponent(".lock").path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
guard lock >= 0 else { posixFail("ロック") }
while flock(lock, LOCK_EX) != 0 { if errno != EINTR { posixFail("ロック") } }

let target = reports.appendingPathComponent("\(provider)-\(id).json")
var old: [String: Any] = [:]
var info = stat()
if lstat(target.path, &info) == 0 {
    guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid() else { fail("安全でないファイル: \(target.path)") }
    guard let data = try? Data(contentsOf: target) else { fail("読み込めません: \(target.path)") }
    old = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
} else if errno != ENOENT { posixFail(target.path) }
if let state = input["state"] {
    old["reason"] = nil
    if ["done", "failed", "idle"].contains(state) { old["tool"] = nil }
}
var report: [String: Any] = ["provider": provider, "id": id]
for key in fields { if let value = input[key] ?? (old[key] as? String), !value.isEmpty { report[key] = value } }
// state・tool・reason は個別に時刻を持つ。指定しなかった項目は以前の時刻のまま失効させる。
let now = Date().timeIntervalSince1970
func pastTime(_ value: Any?) -> Double? {
    guard let time = value as? Double, time >= 0, time <= now else { return nil }
    return time
}
var times: [String: Double] = [:]
for key in ["state", "tool", "reason"] where report[key] != nil {
    // 旧形式には項目別の時刻がないため、全体の updated を引き継ぐ。
    let time = input[key] != nil ? now : pastTime(old[key + "Updated"]) ?? pastTime(old["updated"]) ?? 0
    times[key] = time
    report[key + "Updated"] = time
}
// updated は旧版の読取側との互換用 (整数秒)。state があればその時刻とし、古い state を新しく見せない。
report["updated"] = Int(times["state"] ?? times.values.max() ?? now)

let temporary = reports.appendingPathComponent(".\(UUID().uuidString).tmp")
do {
    let data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys])
    try data.write(to: temporary, options: .withoutOverwriting)
    guard chmod(temporary.path, 0o600) == 0, rename(temporary.path, target.path) == 0 else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
} catch { unlink(temporary.path); fail("保存できません: \(error.localizedDescription)") }
