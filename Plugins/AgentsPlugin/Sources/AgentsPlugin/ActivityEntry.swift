import Foundation

struct ActivityEntry: Identifiable, Sendable, Equatable, Codable {
    static let limit = 10

    let id: UUID
    private(set) var call: ToolCall
    let title: String
    let detail: String?
    let startedAt: Date
    private(set) var isComplete: Bool
    private(set) var didFail: Bool

    init(event: HookEvent, at timestamp: Date, isComplete: Bool, didFail: Bool = false) {
        id = UUID()
        call = ToolCall(event)
        title = event.activityDescription ?? call.name
        detail = Self.detail(for: call.name, input: call.input)
        startedAt = timestamp
        self.isComplete = isComplete
        self.didFail = didFail
        if isComplete { call.input = nil }
    }

    var openCall: ToolCall? {
        isComplete ? nil : call
    }

    mutating func complete(didFail: Bool) {
        isComplete = true
        self.didFail = didFail
        call.input = nil
    }

    var systemImage: String {
        switch call.name {
        case "Read": "doc.text"
        case "Edit", "MultiEdit", "NotebookEdit": "pencil"
        case "Write": "doc.badge.plus"
        case "Bash": "terminal"
        case "Grep", "Glob": "magnifyingglass"
        case "WebFetch", "WebSearch": "globe"
        case "Task", "Agent": "person.2"
        case "ExitPlanMode": "list.bullet.clipboard"
        default: "wrench"
        }
    }

    static func detail(for toolName: String, input: JSONValue?) -> String? {
        func lines(_ key: String, in value: JSONValue?) -> Int? {
            value?[key]?.stringValue.map(lineCount)
        }
        switch toolName {
        case "Edit":
            guard let added = lines("new_string", in: input), let removed = lines("old_string", in: input) else { return nil }
            return "+\(added) −\(removed)"
        case "MultiEdit":
            let edits = input?["edits"]?.arrayValue ?? []
            let added = edits.compactMap { lines("new_string", in: $0) }.reduce(0, +)
            let removed = edits.compactMap { lines("old_string", in: $0) }.reduce(0, +)
            return edits.isEmpty ? nil : "+\(added) −\(removed)"
        case "Write":
            return lines("content", in: input).map { "\($0) lines" }
        case "Read":
            guard let offset = lineNumber(input?["offset"] ?? .number(1)) else { return nil }
            if let limit = lineNumber(input?["limit"]) {
                return "lines \(offset)–\(offset + limit - 1)"
            }
            return offset > 1 ? "from line \(offset)" : nil
        case "Grep", "Glob":
            return input?["path"]?.stringValue.map { ($0 as NSString).lastPathComponent }
        default:
            return nil
        }
    }

    private static func lineNumber(_ value: JSONValue?) -> Int? {
        guard case .number(let number)? = value, (0...Double(Int32.max)).contains(number) else { return nil }
        return Int(number)
    }

    static func lineCount(_ text: String) -> Int {
        text.isEmpty ? 0 : text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
    }
}

extension ActivityEntry {
    private enum LegacyKeys: String, CodingKey {
        case toolName
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        call = try container.decodeIfPresent(ToolCall.self, forKey: .call)
            ?? ToolCall(name: decoder.container(keyedBy: LegacyKeys.self).decode(String.self, forKey: .toolName))
        title = try container.decode(String.self, forKey: .title)
        detail = try container.decodeIfPresent(String.self, forKey: .detail)
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        isComplete = try container.decode(Bool.self, forKey: .isComplete)
        didFail = try container.decode(Bool.self, forKey: .didFail)
    }
}
