import Foundation

enum TranscriptReader {
    static let tailSize: UInt64 = 512 << 10

    static func lastPrompt(at path: String) -> String? {
        lastMatch(at: path, prompt(in:))
    }

    static func lastAntigravityPrompt(at path: String) -> String? {
        lastMatch(at: path, antigravityPrompt(in:))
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

    private static func lastMatch(at path: String, _ match: (Data) -> String?) -> String? {
        guard let handle = openRegularFile(at: path) else { return nil }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(),
              (try? handle.seek(toOffset: end > tailSize ? end - tailSize : 0)) != nil,
              let data = try? handle.read(upToCount: Int(tailSize))
        else { return nil }
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() {
            if let prompt = match(Data(line)) { return prompt }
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
