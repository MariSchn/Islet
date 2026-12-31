import Foundation

enum TranscriptReader {
    static let tailSize: UInt64 = 512 << 10

    static func lastPrompt(at path: String) -> String? {
        lastMatch(at: path, prompt(in:))
    }

    static func lastAntigravityPrompt(at path: String) -> String? {
        lastMatch(at: path, antigravityPrompt(in:))
    }

    /// The agent's last message since the last prompt. `nil` for agents whose hooks report it.
    static func lastAnswer(at path: String, of agent: AgentSession.Agent) -> String? {
        switch agent {
        case .cursor: lastMatch(at: path, cursorAnswer(in:)) ?? nil
        case .antigravity: lastMatch(at: path, antigravityAnswer(in:)) ?? nil
        case .claudeCode, .codex, .pi: nil
        }
    }

    static func antigravityParent(at path: String) -> String? {
        firstLine(at: path).flatMap(antigravityParent(in:))
    }

    static func finishedTasks(at path: String, among tasks: [BackgroundTask]) -> [String] {
        mappedFile(at: path).map { Array(BackgroundTask.finishedIDs(of: tasks, in: $0)) } ?? []
    }

    static func answeredCalls(at path: String, among calls: [ToolCall]) -> Set<String> {
        Dictionary(grouping: calls, by: \.agentID).reduce(into: []) { answered, asking in
            guard let data = mappedFile(at: transcript(ofAgent: asking.key, in: path)) else { return }
            answered.formUnion(answeredCalls(in: data, among: asking.value))
        }
    }

    /// Whether the transcript of a local session ends in the middle of a turn. `false` for agents whose transcripts don't tell.
    static func isTurnRunning(in session: AgentSession) -> Bool {
        guard !session.isRemote, let path = session.transcriptPath else { return false }
        switch session.agent {
        case .claudeCode: return lastMatch(at: path, isTurnRunning(after:)) ?? false
        case .codex: return isCodexTurnRunning(at: path)
        case .cursor, .antigravity, .pi: return false
        }
    }

    private static func isTurnRunning(after line: Data) -> Bool? {
        guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              entry["isSidechain"] as? Bool != true,
              let message = entry["message"] as? [String: Any]
        else { return nil }
        if entry["type"] as? String == "assistant" {
            return message["stop_reason"] as? String == "tool_use" && entry["isApiErrorMessage"] as? Bool != true
        }
        if TranscriptMonitor.isInterruption(line) { return false }
        let blocks = message["content"] as? [[String: Any]] ?? []
        return blocks.contains { $0["type"] as? String == "tool_result" } || prompt(in: line) != nil ? true : nil
    }

    private static func isCodexTurnRunning(at path: String) -> Bool {
        guard let data = mappedFile(at: path),
              let start = data.range(of: Data(#""task_started""#.utf8), options: .backwards)
        else { return false }
        return [#""task_complete""#, #""turn_aborted""#].allSatisfy { data.range(of: Data($0.utf8), in: start.upperBound..<data.endIndex) == nil }
    }

    /// IDs of the calls that have started or ended. Claude Code writes neither line before the user has answered.
    static func answeredCalls(in lines: Data, among calls: [ToolCall]) -> Set<String> {
        Set(calls.compactMap(\.id).filter { id in
            [#""toolUseId":"\#(id)""#, #""tool_use_id":"\#(id)""#].contains { lines.range(of: Data($0.utf8)) != nil }
        })
    }

    /// Claude Code keeps the transcripts of subagents in a folder next to the main one.
    static func transcript(ofAgent agentID: String?, in path: String) -> String {
        agentID.map { "\((path as NSString).deletingPathExtension)/subagents/agent-\($0).jsonl" } ?? path
    }

    private static func mappedFile(at path: String) -> Data? {
        guard let handle = openRegularFile(at: path) else { return nil }
        try? handle.close()
        return try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped)
    }

    static func firstLine(at path: String) -> Data? {
        guard let handle = openRegularFile(at: path) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 64 << 10), let newline = data.firstIndex(of: UInt8(ascii: "\n")) else { return nil }
        return Data(data[data.startIndex..<newline])
    }

    static func antigravityParent(in line: Data) -> String? {
        guard let text = String(data: line, encoding: .utf8),
              text.contains(#""type":"SYSTEM_MESSAGE""#),
              let match = text.firstMatch(of: /sender=([0-9A-Za-z-]+)/)
        else { return nil }
        return String(match.1)
    }

    static func openRegularFile(at path: String) -> FileHandle? {
        var info = stat()
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return FileHandle(forReadingAtPath: path)
    }

    private static func lastMatch<Match>(at path: String, _ match: (Data) -> Match?) -> Match? {
        guard let handle = openRegularFile(at: path) else { return nil }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(),
              (try? handle.seek(toOffset: end > tailSize ? end - tailSize : 0)) != nil,
              let data = try? handle.read(upToCount: Int(tailSize))
        else { return nil }
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() {
            if let match = match(Data(line)) { return match }
        }
        return nil
    }

    static func antigravityPrompt(in line: Data) -> String? {
        guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              entry["type"] as? String == "USER_INPUT",
              let content = entry["content"] as? String,
              let start = content.range(of: "<USER_REQUEST>"),
              let end = content.range(of: "</USER_REQUEST>", range: start.upperBound..<content.endIndex)
        else { return nil }
        let trimmed = content[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The inner value is `nil` for a prompt.
    private static func cursorAnswer(in line: Data) -> String?? {
        guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let role = entry["role"] as? String else { return nil }
        if role == "user" { return .some(nil) }
        let blocks = (entry["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
        let text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
        return text.isEmpty ? nil : text
    }

    /// The inner value is `nil` for a prompt.
    private static func antigravityAnswer(in line: Data) -> String?? {
        guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let type = entry["type"] as? String else { return nil }
        if type == "USER_INPUT" { return .some(nil) }
        guard type == "PLANNER_RESPONSE", let content = entry["content"] as? String, !content.isEmpty else { return nil }
        return content
    }

    static func prompt(in line: Data) -> String? {
        guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              entry["type"] as? String == "user",
              entry["isMeta"] as? Bool != true,
              entry["isSidechain"] as? Bool != true,
              entry["isCompactSummary"] as? Bool != true,
              entry["isVisibleInTranscriptOnly"] as? Bool != true,
              let message = entry["message"] as? [String: Any]
        else { return nil }
        let text: String
        if let content = message["content"] as? String {
            text = content
        } else if let blocks = message["content"] as? [[String: Any]], !blocks.contains(where: { $0["type"] as? String == "tool_result" }) {
            text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
        } else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("<"), !trimmed.hasPrefix("[Request interrupted") else { return nil }
        return trimmed
    }
}
