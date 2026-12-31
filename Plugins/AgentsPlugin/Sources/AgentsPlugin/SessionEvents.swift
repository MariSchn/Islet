import Foundation

/// What events mean for a session: where its turn is, which prompts are open and what works in the background.
extension AgentSession {
    mutating func updateDetails(from event: HookEvent, localHost: String) {
        agent = event.agent
        // Subagents can work in a folder of their own, such as a worktree.
        if let eventCwd = event.cwd, event.agentID == nil || cwd == nil { cwd = eventCwd }
        if let eventHost = event.host {
            host = eventHost
            isRemote = event.isFromRemoteHost || eventHost.caseInsensitiveCompare(localHost) != .orderedSame
        }
        isUnreachable = false
        isDelegated = event.isDelegated ?? isDelegated
        terminal = event.terminal ?? terminal
        tty = event.tty ?? tty
        pid = event.pid ?? pid
        tmux = event.tmux ?? tmux
        transcriptPath = event.transcriptPath ?? transcriptPath
        if let eventModel = event.model, event.agentID == nil {
            model = eventModel
            if agent == .codex || agent == .cursor { details.model = eventModel }
            if agent == .cursor, let effort = event.effort { details.effort = effort }
            if agent == .antigravity || agent == .claudeCode, !hasStatusLineModel {
                details.model = eventModel
                details.effort = event.effort
                details.contextPercentage = event.contextPercentage ?? details.contextPercentage
            }
        }
        if agent == .codex || agent == .antigravity, let branch = event.branch {
            details.branch = branch
        }
        if let eventTitle = event.title, !hasStatusLineTitle { title = eventTitle }
        if event.toolName == "ExitPlanMode", let eventPlan = event.toolInput?["plan"]?.stringValue {
            plan = eventPlan
        }
    }

    /// Returns `false` for events that say nothing about the session.
    mutating func advance(on event: HookEvent, at timestamp: Date, answersCodexPermissionsInTerminal: Bool) -> Bool {
        let earlierTasks = backgroundTasks
        let isTurnOpen = turn == .working || !awaitedTasks.isEmpty
        BackgroundTask.update(&backgroundTasks, for: event, at: timestamp)
        endWork(ofAgents: Set(earlierTasks.map(\.id)).subtracting(backgroundTasks.map(\.id)))

        switch event.kind {
        case .sessionStart:
            // T3 Code starts the agent again before it brings the result of a task.
            if t3Tasks.isEmpty { turn = .starting }
            activity = nil
            notice = nil
            closeRequests { _ in true }
        case .userPromptSubmit:
            if !event.isTaskNotification {
                let isInBackground = isInBackground
                task = event.prompt.map(Self.summarize)
                plan = nil
                closeRequests { !isInBackground($0) }
            }
            turn = .working
            activity = nil
            answer = nil
            notice = nil
            t3Tasks = []
            // With the result of a task that it waits for, the turn goes on.
            if !event.isTaskNotification || !isTurnOpen { turnStartedAt = timestamp }
        case .preToolUse:
            closeRequests(answeredBefore: event)
            continueTurn(on: event)
            activity = event.activityDescription
            record(event, at: timestamp)
            if event.agent == .codex, let question = PendingRequest(ToolCall(event)), !question.isAnswerable {
                pendingRequests.removeAll { !$0.isAnswerable }
                pendingRequests.append(question)
            }
        case .postToolUse, .postToolUseFailure:
            closeRequest(answeredBy: event)
            continueTurn(on: event)
            activity = event.activityDescription
            record(event, at: timestamp)
        case .permissionDenied:
            closeRequest(answeredBy: event)
            activity = event.activityDescription.map { "Denied: \($0)" } ?? "Denied a tool call"
            record(event, at: timestamp)
        case .permissionRequest where event.agent == .codex && event.isInAutoMode:
            continueTurn(on: event)
            activity = activity ?? event.activityDescription
        case .permissionRequest:
            continueTurn(on: event)
            ask(event, inTerminal: event.agent == .codex && answersCodexPermissionsInTerminal)
        case .notification:
            return notify(event)
        case .elicitationResult:
            continueTurn(on: event)
        case .stop:
            endTurn(as: event.isInterruption ? .interrupted : .ended)
            t3Tasks = event.t3Tasks
            let earlierAnswer = answer
            answer = event.isInterruption ? nil : event.lastAssistantMessage
            // A Stop hook of the user can make the agent go on without a prompt.
            if answer != nil, answer != earlierAnswer { isRead = false }
        case .stopFailure:
            endTurn(as: .failed(event.failureDescription))
        case .sessionEnd, .other:
            return false
        }
        return true
    }

    mutating func interrupt() {
        endTurn(as: .interrupted)
        closeRequests { _ in true }
    }

    mutating func updateT3Tasks(_ continuation: T3Database.Continuation) {
        switch continuation {
        case .waiting(let tasks): t3Tasks = tasks
        case .running, .gone: break
        case .stopped: interrupt()
        case .nothing: t3Tasks = []
        }
    }

    /// After a restart, only the next event tells whether the turn still runs, unless the transcript does.
    mutating func suspendUnfinishedTurn() {
        guard state == .working else { return }
        turn = .interrupted
        activity = nil
    }

    mutating func answerRequest(_ id: UUID, with decision: PermissionDecision) {
        guard let index = pendingRequests.firstIndex(where: { $0.id == id }) else { return }
        let call = pendingRequests.remove(at: index).call
        guard decision == .deny else { return }
        activity = "Denied \(call.name)"
        if let entry = activities.lastIndex(of: call, in: \.openCall) {
            activities[entry].complete(didFail: true)
        }
    }

    /// The agent no longer waits for Islet's answer. It drops the connection when its turn is stopped, while a prompt that timed out or lost its tunnel is still open.
    mutating func releaseRequest(_ id: UUID, isStillOpen: Bool) {
        guard let index = pendingRequests.firstIndex(where: { $0.id == id }) else { return }
        let call = pendingRequests.remove(at: index).call
        if isStillOpen {
            requestsInTerminal.append(TerminalRequest(call: call))
        } else if !isInBackground(call) {
            endTurn(as: .interrupted)
        }
    }

    mutating func leaveRequestsToTerminal() {
        requestsInTerminal += pendingRequests.map { TerminalRequest(call: $0.call) }
        pendingRequests = []
    }

    mutating func closeRequests(answeredCalls ids: Set<String>) {
        closeRequests { $0.id.map(ids.contains) == true }
    }

    mutating func endTasks(_ ids: Set<String>) {
        backgroundTasks.removeAll { ids.contains($0.id) }
        endWork(ofAgents: ids)
    }

    /// Only the main agent's events show that the turn goes on, as subagents can work in the background after it.
    private mutating func continueTurn(on event: HookEvent) {
        let isResult = event.kind == .postToolUse || event.kind == .postToolUseFailure
        if event.agentID == nil {
            // Pi tells when a question is answered, and can run other tools next to it.
            if event.agent != .pi || event.kind == .elicitationResult { notice = nil }
            if turn != .interrupted || !isResult { turn = .working }
        } else if turn == .starting || turn == .interrupted && !isResult && !isInBackground(ToolCall(event)) {
            turn = .working
        }
    }

    private mutating func endTurn(as end: Turn) {
        let isInBackground = isInBackground
        turn = end
        activity = nil
        notice = nil
        t3Tasks = []
        closeRequests { !isInBackground($0) && !$0.isAskedInPassing }
        completeActivities { !isInBackground($0) }
    }

    /// Whether a call outlives the turn. Only subagents that work in the background do, and those that they start. Codex's always do.
    private var isInBackground: (ToolCall) -> Bool {
        let hasAgents = agent == .codex || backgroundTasks.contains(where: \.runsAgents)
        return { hasAgents && $0.agentID != nil }
    }

    private mutating func ask(_ event: HookEvent, inTerminal: Bool) {
        var call = ToolCall(event)
        // Prompts come without the ID that the call had when it started.
        if call.id == nil, let entry = activities.lastIndex(of: call, in: \.openCall) {
            call.id = activities[entry].call.id
        }
        if let task = backgroundTasks.firstIndex(where: { $0.id == call.agentID }) {
            backgroundTasks[task].isFromEarlierTurn = false
        }
        let request = PendingRequest(call, permissionSuggestions: event.permissionSuggestions)
        // In auto mode, Claude Code shows some of its prompts only after the hook has replied, and doesn't let the hook answer them.
        let isAnsweredInTerminal = inTerminal || event.agent != .codex && event.isInAutoMode && !call.isQuestion
        if let request, !isAnsweredInTerminal {
            pendingRequests.insert(request, at: pendingRequests.firstIndex { !$0.isAnswerable } ?? pendingRequests.endIndex)
        } else {
            requestsInTerminal.append(TerminalRequest(call: call, reason: request?.attentionReason ?? call.attentionReason))
        }
    }

    private mutating func notify(_ event: HookEvent) -> Bool {
        switch event.notificationType {
        case "permission_prompt":
            if askingCalls.isEmpty { notice = notice ?? event.message ?? "Needs permission" }
        case "elicitation_dialog":
            notice = event.message ?? "Waiting for your answer"
        case "idle_prompt":
            guard turn == .starting || turn == .working, askingCalls.isEmpty else { return false }
            notice = "Waiting for your input"
        default:
            return false
        }
        return true
    }

    /// An agent that starts another tool has its answers, except to permission requests: tools of one reply can run side by side.
    private mutating func closeRequests(answeredBefore event: HookEvent) {
        let isAnswered = { (call: ToolCall) in call.agentID == event.agentID && !call.isAskedInPassing }
        // The transcript shows when a permission request is answered in the terminal.
        let hasTranscript = agent == .claudeCode && !isRemote && transcriptPath != nil
        requestsInTerminal.removeAll { isAnswered($0.call) && ($0.call.isQuestion || $0.call.id == nil || !hasTranscript) }
        if event.toolName != "AskUserQuestion" {
            pendingRequests.removeAll { $0.call.isQuestion && isAnswered($0.call) }
        }
    }

    private mutating func closeRequest(answeredBy event: HookEvent) {
        let call = ToolCall(event)
        if !call.isAskedInPassing {
            if let index = pendingRequests.lastIndex(of: call, in: \.call) { pendingRequests.remove(at: index) }
            if let index = requestsInTerminal.lastIndex(of: call, in: \.call) { requestsInTerminal.remove(at: index) }
        }
        if call.name == "Agent" || call.name == "Task", event.toolResponse?.status != "async_launched", let agentID = event.toolResponse?.agentID {
            endWork(ofAgents: [agentID])
        }
    }

    private mutating func endWork(ofAgents ids: Set<String>) {
        let isOver = { (call: ToolCall) in call.agentID.map(ids.contains) == true }
        closeRequests(where: isOver)
        completeActivities(where: isOver)
    }

    private mutating func closeRequests(where isClosed: (ToolCall) -> Bool) {
        pendingRequests.removeAll { isClosed($0.call) }
        requestsInTerminal.removeAll { isClosed($0.call) }
    }

    private mutating func completeActivities(where isOver: (ToolCall) -> Bool) {
        for index in activities.indices where activities[index].openCall.map(isOver) == true {
            activities[index].complete(didFail: false)
        }
    }

    private mutating func record(_ event: HookEvent, at timestamp: Date) {
        let isComplete = event.kind != .preToolUse
        let didFail = event.kind == .postToolUseFailure || event.kind == .permissionDenied
        if isComplete, let entry = activities.lastIndex(of: ToolCall(event), in: \.openCall) {
            activities[entry].complete(didFail: didFail)
            return
        }
        activities.append(ActivityEntry(event: event, at: timestamp, isComplete: isComplete, didFail: didFail))
        if activities.count > ActivityEntry.limit {
            activities.removeFirst(activities.count - ActivityEntry.limit)
        }
    }

    static func summarize(_ prompt: String) -> String {
        let firstLine = prompt.split(whereSeparator: \.isNewline).first.map(String.init) ?? prompt
        let trimmed = firstLine.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 120 ? String(trimmed.prefix(119)) + "…" : trimmed
    }
}
