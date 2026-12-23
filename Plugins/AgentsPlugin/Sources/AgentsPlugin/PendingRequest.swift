import Foundation

struct PendingRequest: Sendable, Equatable, Identifiable {
    struct Question: Sendable, Equatable {
        struct Option: Sendable, Equatable {
            var label: String
            var description: String?

            init(label: String, description: String? = nil) {
                self.label = label
                self.description = description
            }
        }

        var text: String
        var header: String?
        var options: [Option]
        var multiSelect: Bool

        init(text: String, header: String? = nil, options: [Option], multiSelect: Bool = false) {
            self.text = text
            self.header = header
            self.options = options
            self.multiSelect = multiSelect
        }
    }

    enum Kind: Sendable, Equatable {
        case permission(tool: String, detail: String?)
        case question([Question])
    }

    let id = UUID()
    let call: ToolCall
    let kind: Kind
    let alwaysAllowRule: JSONValue?
    let attentionReason: String

    init?(_ call: ToolCall, permissionSuggestions: [JSONValue]? = nil) {
        self.call = call
        if call.isQuestion {
            guard let questions = Self.questions(from: call.input, requiresOptions: call.name == "AskUserQuestion"), !questions.isEmpty else { return nil }
            kind = .question(questions)
            alwaysAllowRule = nil
            attentionReason = questions.count == 1 ? call.attentionReason : "Has \(questions.count) questions"
        } else {
            guard call.name != "ExitPlanMode" else { return nil }
            kind = .permission(tool: call.name, detail: Self.permissionDetail(of: call))
            alwaysAllowRule = Self.alwaysAllowRule(in: permissionSuggestions)
            attentionReason = call.attentionReason
        }
    }

    var alwaysAllowDescription: String? {
        guard let alwaysAllowRule else { return nil }
        let rules = alwaysAllowRule["rules"]?.arrayValue?.compactMap(Self.ruleDescription).joined(separator: ", ") ?? ""
        let saved = Self.destinationDescription(alwaysAllowRule["destination"]?.stringValue)
        switch (rules.isEmpty, saved) {
        case (false, let saved?): return "\(rules) \(saved)"
        case (false, nil): return rules
        case (true, let saved?): return saved
        case (true, nil): return nil
        }
    }

    private static func alwaysAllowRule(in suggestions: [JSONValue]?) -> JSONValue? {
        suggestions?.first { suggestion in
            suggestion["type"]?.stringValue == "addRules" && suggestion["behavior"]?.stringValue == "allow"
        }
    }

    private static func ruleDescription(_ rule: JSONValue) -> String? {
        guard let toolName = rule["toolName"]?.stringValue else { return nil }
        guard let content = rule["ruleContent"]?.stringValue, !content.isEmpty else { return toolName }
        return "\(toolName)(\(content))"
    }

    private static func destinationDescription(_ destination: String?) -> String? {
        switch destination {
        case "localSettings": "for this project, only you"
        case "projectSettings": "for this project"
        case "userSettings": "for all projects"
        case "session": "for this session"
        default: nil
        }
    }

    var isAnswerable: Bool {
        !ToolCall.codexQuestionTools.contains(call.name)
    }

    private static func questions(from input: JSONValue?, requiresOptions: Bool) -> [Question]? {
        input?["questions"]?.arrayValue?.compactMap { item in
            guard let text = item["question"]?.stringValue ?? item["title"]?.stringValue else { return nil }
            let options = item["options"]?.arrayValue?.compactMap { option in
                (option["label"]?.stringValue ?? option.stringValue).map { Question.Option(label: $0, description: option["description"]?.stringValue) }
            } ?? []
            guard !options.isEmpty || !requiresOptions else { return nil }
            return Question(text: text, header: item["header"]?.stringValue, options: options, multiSelect: item["multiSelect"]?.boolValue ?? false)
        }
    }

    /// Everything that isn't known to be described by one value is shown as it is, so that nobody allows what they can't see.
    private static func permissionDetail(of call: ToolCall) -> String? {
        let detail: String? = switch call.name {
        case "Bash", "Shell", "shell", "exec_command", "apply_patch": call.command
        case "Read", "Edit", "MultiEdit", "Write": call.input?["file_path"]?.stringValue
        case "NotebookEdit": call.input?["notebook_path"]?.stringValue
        case "WebFetch": call.input?["url"]?.stringValue
        case "WebSearch": call.input?["query"]?.stringValue
        case "Task", "Agent": call.input?["description"]?.stringValue
        default: nil
        }
        return detail ?? call.input.flatMap { $0 == .null || $0 == .object([:]) ? nil : $0.json }
    }
}

/// A prompt that only the agent's own window can answer.
struct TerminalRequest: Sendable, Equatable, Codable {
    var call: ToolCall
    var reason = "Waiting for your answer in the terminal"
}

enum PermissionDecision: Sendable, Equatable {
    case allow
    case allowAlways
    case deny
    case answers([String: String])

    func reply(for request: PendingRequest) -> HookReply {
        var decision: [String: JSONValue]
        switch self {
        case .allow:
            decision = ["behavior": .string("allow")]
        case .allowAlways:
            decision = ["behavior": .string("allow")]
            if let rule = request.alwaysAllowRule {
                decision["updatedPermissions"] = .array([rule])
            }
        case .deny:
            decision = ["behavior": .string("deny"), "message": .string("The user denied this request in Islet.")]
        case .answers(let answers):
            var input: [String: JSONValue] = [:]
            if case .object(let object)? = request.call.input { input = object }
            input["answers"] = .object(answers.mapValues { JSONValue.string($0) })
            decision = ["behavior": .string("allow"), "updatedInput": .object(input)]
        }
        let output: JSONValue = .object([
            "hookSpecificOutput": .object([
                "hookEventName": .string("PermissionRequest"),
                "decision": .object(decision),
            ]),
        ])
        return HookReply(body: output.json)
    }
}
