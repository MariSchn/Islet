import Foundation

/// An entry of the thread list that a T3 Code server keeps for T3 Code's own apps.
struct T3Thread: Sendable, Decodable {
    struct ModelSelection: Sendable, Decodable {
        var model: String
        var options: JSONValue?
    }

    struct Lineage: Sendable, Decodable {
        var relationshipToParent: String?
        var sideChat: Bool?
        var workflowStep: Bool?
    }

    struct Request: Sendable, Decodable {
        var kind: String
        var userOnly: Bool?
    }

    struct PendingTask: Sendable, Decodable {
        var taskId: String
        var kind: String
        var description: String?
        var awaited: Bool?
        var needsUserAction: Bool?
    }

    var id: String
    var projectId: String
    var title: String
    var creationSource: String
    var providerInstanceId: String
    var modelSelection: ModelSelection
    var branch: String?
    var lineage: Lineage
    var status: String
    var activeRunId: String?
    var latestRunId: String?
    var activityRunStatus: String?
    var activityRunStartedAt: Date?
    var latestRunRequestedAt: Date?
    var latestRunStartedAt: Date?
    var latestRunCompletedAt: Date?
    var latestRunStopRequested: Bool?
    var latestRunBackgroundWake: Bool?
    var latestRunQuiet: Bool?
    var latestUserAuthoredMessageAt: Date?
    var lastError: String?
    var pendingRuntimeRequest: Request?
    var pendingBackgroundTasks: [PendingTask]?
    var runningSubagentCount: Int?
    var settledOverride: String?
    var delegatedFrom: JSONValue?
    var createdAt: Date
    var updatedAt: Date
}

struct T3Project: Sendable, Decodable {
    var id: String
    var workspaceRoot: String
}

/// Follows the rules by which T3 Code itself tells its users about a thread (`agentAwareness.ts`).
extension T3Thread {
    /// Additional instances of an agent are called `<agent>_<name>`, unless the user has chosen another ID.
    private static let agents: [Substring: AgentSession.Agent] = ["claudeAgent": .claudeCode, "codex": .codex, "antigravity": .antigravity, "cursor": .cursor, "pi": .pi]

    /// Returns `nil` for threads that don't belong into a list, and for agents that Islet doesn't know.
    func session(on host: String, of server: String, in directory: String?) -> AgentSession? {
        guard let agent = Self.agents[providerInstanceId.prefix { $0 != "_" }] else { return nil }
        let turnStartedAt = activityRunStartedAt ?? latestRunStartedAt ?? latestRunRequestedAt ?? createdAt
        let endedAt = turn == .working ? nil : latestRunCompletedAt
        var session = AgentSession(id: id, agent: agent, turn: turn, startedAt: createdAt, turnStartedAt: turnStartedAt, updatedAt: endedAt ?? updatedAt)
        session.host = host
        session.isRemote = true
        session.t3Server = server
        session.t3Run = activeRunId ?? latestRunId
        session.t3PromptedAt = latestUserAuthoredMessageAt
        session.terminal = .t3Code
        session.model = modelSelection.model
        session.cwd = directory
        session.title = title
        session.notice = notice
        session.backgroundTasks = awaitedTasks
        session.details.model = SessionDetails.claudeModelName(id: modelSelection.model)
        session.details.effort = modelSelection.options?.arrayValue?.compactMap { $0["value"]?.stringValue }.first(where: SessionDetails.effortLevels.contains)
        session.details.branch = branch
        return isListed(as: session.state) ? session : nil
    }

    private var turn: AgentSession.Turn {
        switch activityRunStatus ?? status {
        case "preparing", "starting", "running", "waiting": .working
        case "queued": .starting
        case "completed" where latestRunStopRequested != true: .ended
        case "failed": .failed(lastError.map(AgentSession.summarize) ?? "The request failed")
        default: .interrupted
        }
    }

    private var notice: String? {
        if let kind = pendingRuntimeRequest?.kind, kind != "auth_refresh" {
            return kind == "user_input" ? "Has a question" : "Needs permission"
        }
        return pendingBackgroundTasks?.contains { $0.needsUserAction == true } == true ? "Waiting for your input" : nil
    }

    /// The tasks after which the agent goes on. Other commands and monitors can be a dev server that keeps running.
    private var awaitedTasks: [BackgroundTask] {
        (pendingBackgroundTasks ?? []).filter { task in
            switch task.kind {
            case "command": task.awaited == true
            // A monitor wakes the agent for every line, and the agent isn't done after each of them.
            case "monitor": task.awaited == true || latestRunBackgroundWake == true && settledOverride != "settled" && !task.taskId.hasPrefix("pull-request-watch:")
            default: true
            }
        }.map { BackgroundTask(id: $0.taskId, kind: $0.kind, description: $0.description) }
    }

    private func isListed(as state: AgentSession.State) -> Bool {
        if lineage.relationshipToParent == "subagent" {
            // Subagents of the agent itself ask through their parent.
            return creationSource != "provider" && needsUser
        }
        // A quiet run is a scheduled check without news. Tasks from another machine report to the agent there.
        let isOver = state.isFinished && (settledOverride == "settled" || latestRunQuiet == true || delegatedFrom != nil)
        return lineage.sideChat != true && lineage.workflowStep != true && !isOver
    }

    /// Whether a subagent waits for something that its parent can't answer.
    private var needsUser: Bool {
        if pendingBackgroundTasks?.contains(where: { $0.needsUserAction == true }) == true { return true }
        guard let request = pendingRuntimeRequest, request.kind != "auth_refresh" else { return false }
        // The row of a subagent that is done can still have its last request.
        return request.userOnly == true || request.kind != "user_input" && (activityRunStatus != nil || runningSubagentCount ?? 0 > 0)
    }
}
