import Foundation

/// Identifies a tool call in the events, prompts and history entries that mention it.
struct ToolCall: Sendable, Equatable, Codable {
    var name: String
    var input: JSONValue?
    var id: String?
    var agentID: String?

    /// Inputs can be long and hold secrets, so they are never saved.
    private enum CodingKeys: String, CodingKey {
        case name, id, agentID
    }
}

extension ToolCall {
    static let codexQuestionTools: Set = ["request_user_input", "request_user_input_async"]

    init(_ event: HookEvent) {
        self.init(name: event.toolName ?? "Tool", input: event.toolInput, id: event.toolUseID, agentID: event.agentID)
    }

    var isQuestion: Bool {
        name == "AskUserQuestion" || Self.codexQuestionTools.contains(name)
    }

    /// Codex works on after asking this one, which stays open until the next prompt.
    var isAskedInPassing: Bool {
        name == "request_user_input_async"
    }

    var description: String {
        func file(_ key: String) -> String? {
            input?[key]?.stringValue.map { ($0 as NSString).lastPathComponent }
        }
        switch name {
        case "Read": return file("file_path").map { "Read \($0)" } ?? "Read"
        case "Edit", "MultiEdit": return file("file_path").map { "Edit \($0)" } ?? "Edit"
        case "Write": return file("file_path").map { "Write \($0)" } ?? "Write"
        case "NotebookEdit": return file("notebook_path").map { "Edit \($0)" } ?? "Edit notebook"
        case "Bash", "Shell", "shell", "exec_command": return input?["description"]?.stringValue ?? command.map { "$ \($0)" } ?? "Run command"
        case "apply_patch": return "Apply patch"
        case "Grep": return input?["pattern"]?.stringValue.map { "Search \($0)" } ?? "Search"
        case "Glob": return input?["pattern"]?.stringValue.map { "Find \($0)" } ?? "Find files"
        case "WebFetch": return input?["url"]?.stringValue.map { "Fetch \($0)" } ?? "Fetch"
        case "WebSearch": return input?["query"]?.stringValue.map { "Search web: \($0)" } ?? "Search web"
        case "Task", "Agent": return input?["description"]?.stringValue.map { "Agent: \($0)" } ?? "Run agent"
        default: return input?["toolSummary"]?.stringValue ?? name
        }
    }

    /// Why the user is needed, as a sentence that starts with the agent.
    var attentionReason: String {
        let description = description
        switch name {
        case _ where isQuestion: return "Has a question"
        case "ExitPlanMode": return "Has a plan to approve"
        case "Task", "Agent": return "Wants to start an agent"
        case _ where isBareCommand: return "Wants to run \(description.dropFirst(2))"
        // Codex describes a command with a question, such as "Do you want to push the branch?".
        case _ where command != nil && description.contains("?"): return description
        case _ where description == name: return "Wants to use \(name)"
        default:
            let isAcronym = description.dropFirst().first?.isUppercase == true
            return "Wants to \(isAcronym ? description : description.prefix(1).lowercased() + description.dropFirst())"
        }
    }

    /// A command without a description.
    var isBareCommand: Bool {
        description.hasPrefix("$ ")
    }

    var command: String? {
        guard let value = input?["command"] else { return nil }
        return value.stringValue ?? value.arrayValue?.compactMap(\.stringValue).joined(separator: " ")
    }

    /// How well another mention fits this call, where lower is better, or `nil` if it belongs to a different call.
    fileprivate func distance(to other: ToolCall) -> Int? {
        guard name == other.name, agentID == other.agentID else { return nil }
        if let id, let otherID = other.id { return id == otherID ? 0 : nil }
        if input == other.input { return 1 }
        // A prompt can add a description to the input, and the result of a question its answers.
        if Self.contains(input, other.input) || Self.contains(other.input, input) { return 2 }
        return input == nil || other.input == nil || isQuestion ? 3 : nil
    }

    private static func contains(_ whole: JSONValue?, _ part: JSONValue?) -> Bool {
        guard case .object(let whole)? = whole, case .object(let part)? = part else { return false }
        return part.allSatisfy { whole[$0.key] == $0.value }
    }
}

extension BidirectionalCollection {
    /// The latest element that mentions the given call: by its ID if both have one, otherwise the one with the closest input.
    func lastIndex(of call: ToolCall, in mentionedCall: (Element) -> ToolCall?) -> Index? {
        indices.reversed().compactMap { index in mentionedCall(self[index])?.distance(to: call).map { (index: index, distance: $0) } }
            .min { $0.distance < $1.distance }?.index
    }
}
