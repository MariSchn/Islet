import Foundation

/// Reads what no hook reports from the transcripts of local sessions: stopped and failed turns, and prompts answered outside Islet.
@MainActor
final class TranscriptMonitor {
    nonisolated static let markers: Set<String> = ["[Request interrupted by user]", "[Request interrupted by user for tool use]"]
    static let pollInterval: Duration = .seconds(1)
    private static let markerPrefix = Data("[Request interrupted by user".utf8)
    private static let codexInterruption = Data(#""turn_aborted""#.utf8)
    private static let codexCompletion = Data(#""task_complete""#.utf8)

    private struct Source: Hashable {
        let sessionID: String
        let agentID: String?
    }

    private struct Watch {
        let path: String
        let turnStartedAt: Date?
        var askingCalls: [ToolCall] = []
        var offset: UInt64
    }

    private var watches: [Source: Watch] = [:]
    private var task: Task<Void, Never>?
    private let onInterrupt: (String) -> Void
    private let onFailure: (HookEvent) -> Void
    private let onAnswer: (_ sessionID: String, _ calls: Set<String>) -> Void

    init(onInterrupt: @escaping (String) -> Void, onFailure: @escaping (HookEvent) -> Void = { _ in }, onAnswer: @escaping (_ sessionID: String, _ calls: Set<String>) -> Void = { _, _ in }) {
        self.onInterrupt = onInterrupt
        self.onFailure = onFailure
        self.onAnswer = onAnswer
    }

    func track(_ sessions: [AgentSession]) {
        var next: [Source: Watch] = [:]
        for session in sessions where !session.isRemote {
            guard let transcript = session.transcriptPath else { continue }
            let askingCalls = Dictionary(grouping: session.askingCalls, by: \.agentID)
            for agentID in Set(askingCalls.keys).union(session.turn == .working ? [nil] : []) {
                let source = Source(sessionID: session.id, agentID: agentID)
                let path = TranscriptReader.transcript(ofAgent: agentID, in: transcript)
                let turnStartedAt = agentID == nil ? session.turnStartedAt : nil
                var watch = Watch(path: path, turnStartedAt: turnStartedAt, offset: 0)
                if let existing = watches[source], existing.path == path, existing.turnStartedAt == turnStartedAt {
                    watch.offset = existing.offset
                } else {
                    watch.offset = Self.size(of: path)
                }
                watch.askingCalls = askingCalls[agentID] ?? []
                next[source] = watch
            }
        }
        watches = next
    }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval)
                guard !Task.isCancelled else { return }
                self?.poll()
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        watches = [:]
    }

    func poll() {
        for (source, watch) in watches {
            guard let (lines, offset) = Self.readCompleteLines(of: watch) else { continue }
            watches[source]?.offset = offset
            if source.agentID == nil, Self.containsInterruption(lines) {
                onInterrupt(source.sessionID)
            } else if source.agentID == nil, let failure = Self.codexFailure(in: lines, sessionID: source.sessionID) {
                onFailure(failure)
            } else {
                let answered = TranscriptReader.answeredCalls(in: lines, among: watch.askingCalls)
                if !answered.isEmpty { onAnswer(source.sessionID, answered) }
            }
        }
    }

    private static func size(of path: String) -> UInt64 {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.uint64Value ?? 0
    }

    private static func readCompleteLines(of watch: Watch) -> (Data, UInt64)? {
        guard let handle = TranscriptReader.openRegularFile(at: watch.path) else { return nil }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end != watch.offset else { return nil }
        guard end > watch.offset else { return (Data(), end) }
        guard (try? handle.seek(toOffset: watch.offset)) != nil,
              let data = try? handle.read(upToCount: Int(min(end - watch.offset, TranscriptReader.tailSize)))
        else { return nil }
        guard let lastNewline = data.lastIndex(of: UInt8(ascii: "\n")) else {
            return data.count == Int(TranscriptReader.tailSize) ? (Data(), watch.offset + UInt64(data.count)) : nil
        }
        let complete = data[data.startIndex...lastNewline]
        return (Data(complete), watch.offset + UInt64(complete.count))
    }

    static func containsInterruption(_ lines: Data) -> Bool {
        lines.split(separator: UInt8(ascii: "\n")).contains { line in
            (line.range(of: markerPrefix) != nil || line.range(of: codexInterruption) != nil) && isInterruption(Data(line))
        }
    }

    // Codex runs no hook when a turn fails.
    private static func codexFailure(in lines: Data, sessionID: String) -> HookEvent? {
        for line in lines.split(separator: UInt8(ascii: "\n")) where line.range(of: codexCompletion) != nil {
            guard let entry = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  entry["type"] as? String == "event_msg",
                  let payload = entry["payload"] as? [String: Any],
                  payload["type"] as? String == "task_complete",
                  let error = payload["error"] as? [String: Any]
            else { continue }
            return HookEvent(kind: .stopFailure, sessionID: sessionID, error: error["codex_error_info"] as? String, lastAssistantMessage: error["message"] as? String, agent: .codex)
        }
        return nil
    }

    nonisolated static func isInterruption(_ line: Data) -> Bool {
        guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return false }
        if entry["type"] as? String == "event_msg", let payload = entry["payload"] as? [String: Any] {
            return payload["type"] as? String == "turn_aborted" && payload["reason"] as? String == "interrupted"
        }
        guard entry["type"] as? String == "user",
              entry["isSidechain"] as? Bool != true,
              let message = entry["message"] as? [String: Any]
        else { return false }
        if let text = message["content"] as? String {
            return markers.contains(text)
        }
        let blocks = message["content"] as? [[String: Any]] ?? []
        return blocks.contains { $0["type"] as? String == "text" && markers.contains($0["text"] as? String ?? "") }
    }
}
