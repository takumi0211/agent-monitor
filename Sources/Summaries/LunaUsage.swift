import Foundation

/// Store only accounting fields. No conversation, tool arguments or Codex history entries.
enum LunaUsage {
    static let model = "gpt-6-luna"
    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Application Support/Agent/LunaUsage")
    }

    static func record(_ events: Data, at date: Date = Date(), in folder: URL = directory) throws {
        var id: String?
        var counts = [String: Int]()
        for line in events.split(separator: 10) {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else {
                continue
            }
            if event["type"] as? String == "thread.started", let raw = event["thread_id"] as? String {
                id = UUID(uuidString: raw)?.uuidString.lowercased()
            }
            guard event["type"] as? String == "turn.completed", let usage = event["usage"] as? [String: Any],
                let input = usage["input_tokens"] as? Int, let cache = usage["cached_input_tokens"] as? Int,
                let output = usage["output_tokens"] as? Int, input >= 0, cache >= 0, cache <= input, output >= 0
            else { continue }
            counts = ["input_tokens": input, "cached_input_tokens": cache, "output_tokens": output]
        }
        guard !counts.isEmpty else { return }
        let key = id ?? UUID().uuidString.lowercased()
        let stamp = ISO8601DateFormatter().string(from: date)
        var data = Data()
        func append(_ type: String, _ payload: [String: Any]) throws {
            data.append(
                try JSONSerialization.data(withJSONObject: ["type": type, "timestamp": stamp, "payload": payload]))
            data.append(10)
        }
        try append("session_meta", ["id": key, "source": "exec", "originator": "agent_luna"])
        try append("turn_context", ["model": model, "turn_id": key])
        try append(
            "event_msg",
            ["type": "token_count", "info": ["last_token_usage": counts, "total_token_usage": counts]])
        let path = folder.appendingPathComponent(stamp.prefix(10).replacingOccurrences(of: "-", with: "/"))
        try FileManager.default.createDirectory(
            at: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = path.appendingPathComponent(
            "rollout-" + stamp.prefix(19).replacingOccurrences(of: ":", with: "-") + "-" + key + ".jsonl")
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
