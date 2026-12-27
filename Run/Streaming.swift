import Darwin
import Foundation

/// Observe just the provider's own protocol, never model output embedded in the response.
struct SessionOutput {
    let provider: String
    private var bytes = Data()
    private var oversized = false

    init(_ provider: String) { self.provider = provider }

    mutating func receive(_ chunk: Data, end: Bool = false) -> String? {
        guard !oversized else { return nil }
        bytes.append(chunk)
        if provider == "codex" {
            while let newline = bytes.firstIndex(of: 10) {
                let line = bytes[..<newline]
                bytes.removeSubrange(...newline)
                if let id = sessionID(line) { return id }
            }
        }
        if bytes.count > 16 * 1024 * 1024 {
            oversized = true
            bytes.removeAll()
        }
        return end && !oversized ? sessionID(bytes) : nil
    }

    private func sessionID(_ data: Data) -> String? {
        guard let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if provider == "codex" && event["type"] as? String != "thread.started" { return nil }
        return event[provider == "agy" ? "conversation_id" : "thread_id"] as? String
    }
}

func relaySignals(to child: Process) -> [DispatchSourceSignal] {
    [SIGINT, SIGTERM, SIGHUP].map { number in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
        source.setEventHandler { if child.isRunning { kill(child.processIdentifier, number) } }
        source.resume()
        return source
    }
}
