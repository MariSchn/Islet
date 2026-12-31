import Foundation
import IsletCore
import Testing
@testable import AgentsPlugin

@MainActor
struct AgentSessionStoreTests {
    @Test func storesAndUpdatesTheTmuxLocation() {
        let store = AgentSessionStore()
        let first = TmuxLocation(socket: "/tmp/tmux-501/default", serverPID: 10, pane: "%1")
        let second = TmuxLocation(socket: "/tmp/tmux-501/default", serverPID: 10, pane: "%2")
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s1", prompt: "go", tmux: first))
        #expect(store.sessions[0].tmux == first)
        store.apply(HookEvent(kind: .stop, sessionID: "s1"))
        #expect(store.sessions[0].tmux == first)
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s1", prompt: "again", tmux: second))
        #expect(store.sessions[0].tmux == second)
    }

    @Test func cursorRowsOnlyStartWithAChatPromptAndShowStoppedTurnsAsInterrupted() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .postToolUse, sessionID: "inline", toolName: "Read", agent: .cursor))
        store.apply(HookEvent(kind: .stop, sessionID: "inline", agent: .cursor))
        #expect(store.sessions.isEmpty)

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "c1", prompt: "go", agent: .cursor))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "c1", toolName: "Shell", toolInput: .object(["command": .string("ls")]), agent: .cursor))
        #expect(store.sessions.map(\.state) == [.working])
        var stop = HookEvent(kind: .stop, sessionID: "c1", agent: .cursor)
        stop.isInterruption = true
        store.apply(stop)
        #expect(store.sessions.map(\.state) == [.interrupted])
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "c1", prompt: "again", agent: .cursor))
        store.apply(HookEvent(kind: .stop, sessionID: "c1", agent: .cursor))
        #expect(store.sessions.map(\.state) == [.done])
    }

    @Test func antigravityHooksFillTheModelAndBranchUntilTheStatusLineRefinesThem() throws {
        let store = AgentSessionStore()
        var prompt = HookEvent(kind: .userPromptSubmit, sessionID: "c1", prompt: "go", agent: .antigravity)
        prompt.model = "Gemini 3.8 Flash"
        prompt.effort = "high"
        prompt.branch = "main"
        store.apply(prompt)
        #expect(store.sessions[0].details.badgeText == "Gemini 3.8 Flash · high")
        #expect(store.sessions[0].details.branch == "main")

        store.apply(HookEvent(kind: .postToolUse, sessionID: "c1", toolName: "view_file", agent: .antigravity))
        #expect(store.sessions[0].details.branch == "main")
        store.applyStatusLine(try StatusLineUpdate.decode(Data(#"{"session_id":"c1","product":"antigravity","conversation_title":"Fix it","context_window":{"used_percentage":12}}"#.utf8)))
        #expect(store.sessions[0].title == "Fix it")
        #expect(store.sessions[0].details.contextPercentage == 12)
        #expect(store.sessions[0].details.branch == "main")
        #expect(store.sessions[0].details.badgeText == "Gemini 3.8 Flash · high")
    }

    @Test func aNewAntigravityConversationReplacesTheOldOneOfTheSameProcess() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "c1", prompt: "first", agent: .antigravity, host: "mac", pid: 4242))
        store.apply(HookEvent(kind: .stop, sessionID: "c1", agent: .antigravity, host: "mac", pid: 4242))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "other", prompt: "elsewhere", agent: .antigravity, host: "mac", pid: 99))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "c1", toolName: "view_file", agentType: "Subagent", agent: .antigravity, host: "mac", pid: 4242))
        #expect(Set(store.sessions.map(\.id)) == ["c1", "other"])
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "c2", prompt: "second", agent: .antigravity, host: "mac", pid: 4242))
        #expect(Set(store.sessions.map(\.id)) == ["c2", "other"])
    }

    @Test func theAntigravityStatusLineModelWinsOverTheHookModel() throws {
        let store = AgentSessionStore()
        var prompt = HookEvent(kind: .userPromptSubmit, sessionID: "c1", prompt: "go", agent: .antigravity)
        prompt.model = "Claude Sonnet 4 5"
        store.apply(prompt)
        store.applyStatusLine(try StatusLineUpdate.decode(Data(#"{"session_id":"c1","product":"antigravity","model":{"display_name":"Claude Sonnet 4.5 (Thinking)","effort":"high"}}"#.utf8)))
        store.apply(prompt)
        #expect(store.sessions[0].details.badgeText == "Claude Sonnet 4.5 (Thinking) · high")
    }

    @Test func showsTheHookModelForCodexAndClaudeCodeUntilAClaudeStatusLineReportsOne() throws {
        let store = AgentSessionStore()
        var codex = HookEvent(kind: .userPromptSubmit, sessionID: "c", prompt: "go", agent: .codex)
        codex.model = "gpt-5.5"
        store.apply(codex)
        var claude = HookEvent(kind: .stop, sessionID: "a")
        claude.model = "Opus 5.5"
        claude.effort = "high"
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "go"))
        store.apply(claude)
        #expect(store.sessions.first { $0.id == "c" }?.details.model == "gpt-5.5")
        #expect(store.sessions.first { $0.id == "a" }?.details.badgeText == "Opus 5.5 · high")
        var start = HookEvent(kind: .sessionStart, sessionID: "a")
        start.model = "Sonnet 5.5"
        store.apply(start)
        #expect(store.sessions.first { $0.id == "a" }?.details.badgeText == "Sonnet 5.5")
        store.applyStatusLine(try StatusLineUpdate.decode(Data(#"{"session_id":"a","model":{"display_name":"Sonnet 5.5"},"effort":{"level":"low"}}"#.utf8)))
        store.apply(claude)
        #expect(store.sessions.first { $0.id == "a" }?.details.badgeText == "Sonnet 5.5 · low")
    }

    @Test func showsTheContextOfAClaudeSessionWithoutAStatusLine() throws {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "go"))
        var tool = HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Read")
        tool.model = "Opus 5.6"
        tool.contextTokens = 50_000
        tool.contextWindowSize = 200_000
        store.apply(tool)
        #expect(store.sessions[0].details.contextPercentage == 25)
        tool.contextTokens = nil
        store.apply(tool)
        #expect(store.sessions[0].details.contextPercentage == 25)
        store.applyStatusLine(try StatusLineUpdate.decode(Data(#"{"session_id":"a","model":{"display_name":"Opus 5.6"},"context_window":{"used_percentage":30}}"#.utf8)))
        tool.contextTokens = 50_000
        store.apply(tool)
        #expect(store.sessions[0].details.contextPercentage == 30)
    }

    @Test func keepsTheModelOfTheSessionWhileASubagentUsesAnotherOne() {
        let store = AgentSessionStore()
        var tool = HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Agent")
        tool.model = "Opus 5.6"
        tool.effort = "high"
        store.apply(tool)
        var subagentTool = HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Read", agentType: "Explore", agentID: "s")
        subagentTool.model = "Haiku 5.5"
        subagentTool.contextTokens = 1_000
        subagentTool.contextWindowSize = 200_000
        store.apply(subagentTool)
        #expect(store.sessions[0].details.badgeText == "Opus 5.6 · high")
        #expect(store.sessions[0].details.contextPercentage == nil)
    }

    @Test func codexQuestionsNeedAttentionUntilTheNextPrompt() {
        let store = AgentSessionStore()
        let input = JSONValue.object(["questions": .array([.object(["title": .string("Indices or values?"), "options": .array([.string("Indices"), .string("Values")])])])])
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "c", prompt: "go", agent: .codex))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "c", toolName: "request_user_input_async", toolInput: input, agent: .codex))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "c", toolName: "request_user_input_async", toolInput: input, agent: .codex))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "c", toolName: "request_user_input_async", toolInput: input, agent: .codex))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "c", toolName: "Bash", toolInput: .object(["command": .string("ls")]), agent: .codex))
        store.apply(HookEvent(kind: .stop, sessionID: "c", agent: .codex))
        let request = store.sessions[0].pendingRequests
        #expect(request.count == 1)
        #expect(request.first?.kind == .question([PendingRequest.Question(text: "Indices or values?", options: [.init(label: "Indices"), .init(label: "Values")])]))
        #expect(request.first?.isAnswerable == false)
        #expect(store.sessions[0].state == .needsAttention("Has a question"))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "c", prompt: "Indices", agent: .codex))
        #expect(store.sessions[0].pendingRequests.isEmpty)
        #expect(store.sessions[0].state == .working)
    }

    @Test func codexPermissionRequestsComeBeforeAPendingQuestion() {
        let store = AgentSessionStore()
        let input = JSONValue.object(["questions": .array([.object(["title": .string("Free-form?")])])])
        store.apply(HookEvent(kind: .preToolUse, sessionID: "c", toolName: "request_user_input_async", toolInput: input, agent: .codex))
        store.apply(HookEvent(kind: .permissionRequest, sessionID: "c", toolName: "shell", toolInput: .object(["command": .array([.string("ls")])]), agent: .codex))
        #expect(store.sessions[0].pendingRequests.count == 2)
        #expect(store.sessions[0].pendingRequest?.isAnswerable == true)
        #expect(store.sessions[0].state == .needsAttention("Wants to run ls"))
        store.apply(HookEvent(kind: .stopFailure, sessionID: "c", error: "rate_limit", agent: .codex))
        #expect(store.sessions[0].status == .failed)
    }

    @Test func aQuestionFromCodexIsShownAsItIs() {
        let store = AgentSessionStore()
        let input = JSONValue.object(["command": .string("git push"), "description": .string("Do you want to push the branch?")])
        store.apply(HookEvent(kind: .permissionRequest, sessionID: "notch", toolName: "Bash", toolInput: input, agent: .codex))
        store.answersCodexPermissionsInTerminal = true
        store.apply(HookEvent(kind: .permissionRequest, sessionID: "terminal", toolName: "Bash", toolInput: input, agent: .codex))
        #expect(store.sessions.map(\.state) == [.needsAttention("Do you want to push the branch?"), .needsAttention("Do you want to push the branch?")])
    }

    @Test func codexPermissionRequestsCanBeLeftToTheTerminal() async {
        let store = AgentSessionStore()
        store.answersCodexPermissionsInTerminal = true
        let input = JSONValue.object(["command": .string("ls")])
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "c", prompt: "go", agent: .codex))
        let reply = await store.handle(HookEvent(kind: .permissionRequest, sessionID: "c", toolName: "Bash", toolInput: input, agent: .codex))
        #expect(reply == .empty)
        #expect(store.sessions[0].pendingRequests.isEmpty)
        #expect(store.sessions[0].state == .needsAttention("Wants to run ls"))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "c", toolName: "Bash", toolInput: input, agent: .codex))
        #expect(store.sessions[0].state == .working)
        store.apply(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "Bash", toolInput: input))
        #expect(store.sessions.first { $0.id == "a" }?.pendingRequests.count == 1)
    }

    @Test func answeredSynchronousCodexQuestionsAreWithdrawn() {
        let store = AgentSessionStore()
        let input = JSONValue.object(["questions": .array([.object(["id": .string("q"), "header": .string("Lang"), "question": .string("Which?"), "options": .array([.object(["label": .string("Swift")])])])])])
        store.apply(HookEvent(kind: .preToolUse, sessionID: "c", toolName: "request_user_input", toolInput: input, agent: .codex))
        #expect(store.sessions[0].state == .needsAttention("Has a question"))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "c", toolName: "request_user_input", toolInput: input, agent: .codex))
        #expect(store.sessions[0].pendingRequests.isEmpty)
        #expect(store.sessions[0].state == .working)
    }

    @Test func recordsRecentToolCallsAndPlans() {
        let store = AgentSessionStore()
        let read = JSONValue.object(["file_path": .string("/a/b.swift")])
        store.apply(HookEvent(kind: .preToolUse, sessionID: "s1", toolName: "Read", toolInput: read))
        #expect(store.sessions[0].activities.map(\.title) == ["Read b.swift"])
        #expect(store.sessions[0].activities[0].isComplete == false)

        store.apply(HookEvent(kind: .postToolUse, sessionID: "s1", toolName: "Read", toolInput: read))
        #expect(store.sessions[0].activities.count == 1)
        #expect(store.sessions[0].activities[0].isComplete == true)

        store.apply(HookEvent(kind: .postToolUse, sessionID: "s1", toolName: "Bash", toolInput: .object(["command": .string("ls")])))
        #expect(store.sessions[0].activities.map(\.title) == ["Read b.swift", "$ ls"])

        for index in 0..<ActivityEntry.limit {
            store.apply(HookEvent(kind: .postToolUse, sessionID: "s1", toolName: "Grep", toolInput: .object(["pattern": .string("\(index)")])))
        }
        #expect(store.sessions[0].activities.count == ActivityEntry.limit)
        #expect(store.sessions[0].activities.first?.title == "Search 0")

        #expect(store.sessions[0].plan == nil)
        store.apply(HookEvent(kind: .permissionRequest, sessionID: "s1", toolName: "ExitPlanMode", toolInput: .object(["plan": .string("# Do it\n- step")])))
        #expect(store.sessions[0].plan == "# Do it\n- step")
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s1", prompt: "go"))
        #expect(store.sessions[0].plan == nil)
    }

    @Test func failedTurnsNeedAttentionUntilTheNextPrompt() async {
        let store = AgentSessionStore()
        var alerts: [AgentSessionStore.Alert] = []
        store.onAlert = { alerts.append($0) }
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s1", cwd: "/tmp/proj", prompt: "go"))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "s1", toolName: "Read", toolInput: .object(["file_path": .string("/a")])))
        store.apply(HookEvent(kind: .stopFailure, sessionID: "s1", error: "rate_limit"))
        #expect(store.sessions[0].state == .failed("Rate limit reached"))
        #expect(store.sessions[0].activity == nil)
        #expect(store.pillStatus(for: DisplaySettings())?.priority == .attention)
        #expect(alerts.count == 1)

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s1", prompt: "try again"))
        #expect(store.sessions[0].state == .working)
    }

    @Test func failedToolCallsAndDenialsAreRecorded() async throws {
        let store = AgentSessionStore()
        let command = JSONValue.object(["command": .string("npm test")])
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s1", prompt: "go"))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "s1", toolName: "Bash", toolInput: command))
        store.apply(HookEvent(kind: .postToolUseFailure, sessionID: "s1", toolName: "Bash", toolInput: command, error: "Exit code 1"))
        #expect(store.sessions[0].activities.count == 1)
        #expect(store.sessions[0].activities[0].isComplete)
        #expect(store.sessions[0].activities[0].didFail)
        #expect(store.sessions[0].state == .working)

        let remove = JSONValue.object(["command": .string("rm -rf /tmp/build")])
        store.apply(HookEvent(kind: .preToolUse, sessionID: "s1", toolName: "Bash", toolInput: remove))
        store.apply(HookEvent(kind: .permissionDenied, sessionID: "s1", toolName: "Bash", toolInput: remove, reason: "[Irreversible Local Destruction]"))
        #expect(store.sessions[0].activity == "Denied: $ rm -rf /tmp/build")
        #expect(store.sessions[0].activities.count == 2)
        #expect(store.sessions[0].activities.last?.didFail == true)
        #expect(store.sessions[0].activities.last?.isComplete == true)

        let reply = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "s1", toolName: "Bash", toolInput: command)) }
        try await waitUntil { store.sessions[0].pendingRequest != nil }
        store.apply(HookEvent(kind: .postToolUseFailure, sessionID: "s1", toolName: "Bash", toolInput: command, error: "Exit code 1"))
        #expect(await reply.value == .empty)
        #expect(store.sessions[0].pendingRequest == nil)
    }

    @Test func aPendingPermissionStillNeedsAttentionWhileSubagentsWork() async throws {
        let store = AgentSessionStore()
        let reply = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "s1", toolName: "Bash", toolInput: .object(["command": .string("make")]))) }
        try await waitUntil { store.sessions.first?.pendingRequest != nil }
        var subagent = HookEvent(kind: .preToolUse, sessionID: "s1", toolName: "Read", toolInput: .object(["file_path": .string("/a")]))
        subagent.agentType = "Explore"
        store.apply(subagent)
        subagent.kind = .postToolUse
        store.apply(subagent)
        #expect(store.sessions[0].state == .needsAttention("Wants to run make"))
        #expect(store.attentionSessions.count == 1)
        store.decide(try #require(store.sessions[0].pendingRequest?.id), .allow)
        _ = await reply.value
        #expect(store.sessions[0].state == .working)
    }

    @Test func delegatedSessionsAreOnlyListedWhileTheyNeedAPermission() async throws {
        let store = AgentSessionStore()
        var alerts: [AgentSessionStore.Alert] = []
        store.onAlert = { alerts.append($0) }
        func event(_ kind: HookEvent.Kind, _ tool: String? = nil, _ input: JSONValue? = nil) -> HookEvent {
            var event = HookEvent(kind: kind, sessionID: "s1", toolName: tool, toolInput: input)
            event.isDelegated = true
            return event
        }
        let command = JSONValue.object(["command": .string("make")])
        let question = JSONValue.object(["questions": .array([.object(["question": .string("Which?"), "options": .array([.string("A")])])])])
        store.apply(event(.userPromptSubmit))
        store.apply(event(.preToolUse, "Bash", command))
        #expect(store.sessions.isEmpty)

        let reply = Task { await store.handle(event(.permissionRequest, "Bash", command)) }
        try await waitUntil { store.sessions.first?.pendingRequest != nil }
        #expect(alerts == [.needsAttention(store.sessions[0])])
        store.decide(try #require(store.sessions[0].pendingRequest?.id), .allow)
        #expect(await reply.value != .empty)
        #expect(store.sessions.isEmpty)

        // The agent that started it answers its questions, so Islet doesn't offer to.
        #expect(await store.handle(event(.permissionRequest, "AskUserQuestion", question)) == .empty)
        #expect(store.sessions.isEmpty)
        store.apply(event(.permissionRequest, "Bash", command))
        #expect(store.sessions[0].pendingRequests.map(\.call.name) == ["Bash"])
        store.apply(event(.postToolUse, "Bash", command))
        #expect(store.sessions.isEmpty)

        store.apply(event(.stop))
        #expect(store.sessions.isEmpty)
        #expect(alerts.count == 2)

        // The user goes on with it in another app.
        var prompt = event(.userPromptSubmit)
        prompt.isDelegated = false
        store.apply(prompt)
        store.apply(HookEvent(kind: .stop, sessionID: "s1"))
        #expect(store.sessions.map(\.state) == [.done])
    }

    @Test func openToolCallsCompleteWhenDeniedAnsweredOrStopped() async throws {
        let store = AgentSessionStore()
        let command = JSONValue.object(["command": .string("make")])
        store.apply(HookEvent(kind: .preToolUse, sessionID: "s1", toolName: "Bash", toolInput: command))
        let reply = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "s1", toolName: "Bash", toolInput: command)) }
        try await waitUntil { store.sessions.first?.pendingRequest != nil }
        store.decide(try #require(store.sessions[0].pendingRequest?.id), .deny)
        _ = await reply.value
        #expect(store.sessions[0].activities.map(\.didFail) == [true])
        #expect(store.sessions[0].activities.allSatisfy { $0.isComplete })

        let question = JSONValue.object(["questions": .array([.object(["question": .string("Which?")])])])
        store.apply(HookEvent(kind: .preToolUse, sessionID: "s1", toolName: "AskUserQuestion", toolInput: question))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "s1", toolName: "AskUserQuestion", toolInput: .object(["questions": question["questions"]!, "answers": .object(["Which?": .string("A")])])))
        #expect(store.sessions[0].activities.count == 2)
        #expect(store.sessions[0].activities.allSatisfy { $0.isComplete })

        store.apply(HookEvent(kind: .preToolUse, sessionID: "s1", toolName: "Read", toolInput: .object(["file_path": .string(String(repeating: "x", count: 1000))])))
        store.apply(HookEvent(kind: .stop, sessionID: "s1"))
        #expect(store.sessions[0].activities.count == 3)
        #expect(store.sessions[0].activities.allSatisfy { $0.isComplete })
    }

    @Test func remoteSessionsWithoutUpdatesAreEventuallyForgotten() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let store = AgentSessionStore(now: { clock }, localHost: { "mac" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "remote", prompt: "x", host: "devbox"))
        store.apply(HookEvent(kind: .stop, sessionID: "remote"))
        store.removeExitedSessions { _ in true }
        #expect(store.sessions.count == 1)
        clock = clock.addingTimeInterval(AgentSessionStore.remoteExpiry + 1)
        store.removeExitedSessions { _ in true }
        #expect(store.sessions.isEmpty)

        store.apply(HookEvent(kind: .notification, sessionID: "asking", message: "Needs permission", notificationType: "permission_prompt", host: "devbox"))
        clock = clock.addingTimeInterval(AgentSessionStore.remoteExpiry + 1)
        store.removeExitedSessions { _ in true }
        #expect(store.sessions.count == 1)
        clock = clock.addingTimeInterval(AgentSessionStore.remoteAttentionExpiry)
        store.removeExitedSessions { _ in true }
        #expect(store.sessions.isEmpty)
    }

    @Test func unknownEventsAreIgnored() async {
        let store = AgentSessionStore()
        #expect(await store.handle(HookEvent(kind: .other, sessionID: "s1")) == .empty)
        #expect(store.sessions.isEmpty)
    }

    @Test func theStatusLineRenamesSessions() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .sessionStart, sessionID: "hidden", cwd: "/p/a"))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "shown", cwd: "/p/b", prompt: "go", title: "old"))

        store.applyStatusLine(StatusLineUpdate(sessionID: "shown", sessionName: "renamed"))
        store.applyStatusLine(StatusLineUpdate(sessionID: "hidden", sessionName: "named early"))
        store.applyStatusLine(StatusLineUpdate(sessionID: "unknown", sessionName: "ignored"))
        store.applyStatusLine(StatusLineUpdate(sessionID: "shown", sessionName: nil))
        #expect(store.sessions.map(\.displayName) == ["renamed"])

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "hidden", prompt: "go"))
        #expect(store.sessions.first { $0.id == "hidden" }?.displayName == "named early")

        store.apply(HookEvent(kind: .stop, sessionID: "shown", title: "from transcript"))
        #expect(store.sessions.first { $0.id == "shown" }?.displayName == "renamed")
    }

    @Test(arguments: [
        ("/Users/me/projects/App", "App"),
        ("/Users/me/.t3/worktrees/App/91c00bdc", "App"),
        ("/home/me/.cursor/worktrees/App/fkx", "App"),
        ("/Users/me/projects/App/.claude/worktrees/fix-login", "App"),
        ("/Users/me/.codex/worktrees/3f2a/App", "App"),
        ("/Users/me/.t3/worktrees/App/91c00bdc/Sources", "Sources"),
        ("/worktrees", "worktrees"),
    ])
    func worktreesAreNamedAfterTheirRepository(folder: String, name: String) {
        let session = AgentSession(id: "s", agent: .codex, cwd: folder, turn: .working, startedAt: .now, turnStartedAt: .now, updatedAt: .now)
        #expect(session.projectName == name)
    }

    @Test func statusLineDetailsKeepPreviousValuesWhenFieldsAreMissing() throws {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .sessionStart, sessionID: "hidden", cwd: "/tmp/hidden"))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "shown", cwd: "/tmp/shown", prompt: "go"))
        let full = SessionDetails(contextPercentage: 40, model: "Opus 4.7", effort: "high", fastMode: true)
        store.applyStatusLine(StatusLineUpdate(sessionID: "shown", sessionName: "named", details: full))
        store.applyStatusLine(StatusLineUpdate(sessionID: "hidden", sessionName: "early", details: full))
        store.applyStatusLine(StatusLineUpdate(sessionID: "shown", sessionName: nil))
        #expect(store.sessions[0].details == full)
        #expect(store.sessions[0].displayName == "named")

        let cleared = try StatusLineUpdate.decode(Data(#"{"session_id":"shown","context_window":{"used_percentage":null},"model":{"display_name":""}}"#.utf8))
        store.applyStatusLine(cleared)
        #expect(store.sessions[0].details == full)

        store.applyStatusLine(StatusLineUpdate(sessionID: "shown", details: SessionDetails(contextPercentage: 12, model: "Sonnet", fastMode: false)))
        #expect(store.sessions[0].details == SessionDetails(contextPercentage: 12, model: "Sonnet", effort: "high", fastMode: false))

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "hidden", prompt: "go"))
        #expect(store.sessions.first { $0.id == "hidden" }?.details == full)
        #expect(store.sessions.first { $0.id == "hidden" }?.displayName == "early")
    }

    @Test func aMissingPullRequestClearsThePreviousOne() throws {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", cwd: "/tmp/proj", prompt: "go"))
        let open = try StatusLineUpdate.decode(Data(#"{"session_id":"s","model":{"display_name":"Opus"},"worktree":{"name":"my-feature"},"pr":{"number":42,"url":"https://example.com/42","review_state":"pending"}}"#.utf8))
        store.applyStatusLine(open)
        #expect(store.sessions[0].details.worktree == "my-feature")
        #expect(store.sessions[0].details.pullRequest?.number == 42)
        #expect(store.sessions[0].details.model == "Opus")

        let closed = try StatusLineUpdate.decode(Data(#"{"session_id":"s"}"#.utf8))
        store.applyStatusLine(closed)
        #expect(store.sessions[0].details.worktree == nil)
        #expect(store.sessions[0].details.pullRequest == nil)
        #expect(store.sessions[0].details.model == "Opus")
    }

    @Test func walksThroughSessionLifecycle() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .sessionStart, sessionID: "s1", cwd: "/tmp/proj"))
        #expect(store.sessions.isEmpty)
        #expect(store.pillStatus(for: DisplaySettings()) == nil)

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s1", prompt: "fix the auth bug\nmore details"))
        #expect(store.sessions.count == 1)
        #expect(store.sessions[0].projectName == "proj")
        #expect(store.sessions[0].task == "fix the auth bug")
        #expect(store.sessions[0].state == .working)
        #expect(store.pillStatus(for: DisplaySettings())?.text == "proj")

        store.apply(HookEvent(kind: .preToolUse, sessionID: "s1", toolName: "Read", toolInput: .object(["file_path": .string("/a/b.swift")])))
        #expect(store.sessions[0].activity == "Read b.swift")
        #expect(store.pillStatus(for: DisplaySettings())?.text == "Read b.swift")

        store.apply(HookEvent(kind: .notification, sessionID: "s1", message: "Claude needs your permission to use Bash", notificationType: "permission_prompt"))
        #expect(store.sessions[0].state == .needsAttention("Claude needs your permission to use Bash"))
        #expect(store.pillStatus(for: DisplaySettings())?.priority == .attention)
        #expect(store.pillStatus(for: DisplaySettings())?.text == "proj needs you")

        store.apply(HookEvent(kind: .postToolUse, sessionID: "s1", toolName: "Bash"))
        #expect(store.sessions[0].state == .working)

        store.apply(HookEvent(kind: .stop, sessionID: "s1"))
        #expect(store.sessions[0].state == .done)
        #expect(store.pillStatus(for: DisplaySettings())?.text == "proj finished")

        store.apply(HookEvent(kind: .notification, sessionID: "s1", notificationType: "idle_prompt"))
        #expect(store.sessions[0].state == .done)

        store.apply(HookEvent(kind: .sessionEnd, sessionID: "s1"))
        #expect(store.sessions.isEmpty)
    }

    @Test func ignoresIrrelevantNotificationsAndCompaction() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", cwd: "/p", prompt: "go"))
        store.apply(HookEvent(kind: .notification, sessionID: "s", message: "Authentication successful", notificationType: "auth_success"))
        #expect(store.sessions[0].state == .working)
        store.apply(HookEvent(kind: .sessionStart, sessionID: "s", source: "compact"))
        #expect(store.sessions[0].state == .working)
        store.apply(HookEvent(kind: .notification, sessionID: "s", notificationType: "idle_prompt"))
        #expect(store.sessions[0].state == .needsAttention("Waiting for your input"))
        store.apply(HookEvent(kind: .notification, sessionID: "s", message: "Pick one", notificationType: "elicitation_dialog"))
        #expect(store.sessions[0].state == .needsAttention("Pick one"))
        store.apply(HookEvent(kind: .elicitationResult, sessionID: "s"))
        #expect(store.sessions[0].state == .working)
    }

    @Test func dismissedSessionsStayHiddenUntilTheNextPrompt() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", cwd: "/p", prompt: "go"))
        store.dismiss("s")
        store.apply(HookEvent(kind: .postToolUse, sessionID: "s", toolName: "Read"))
        store.apply(HookEvent(kind: .stop, sessionID: "s"))
        #expect(store.sessions.isEmpty)
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", prompt: "again"))
        #expect(store.sessions.count == 1)
        #expect(store.sessions[0].task == "again")
    }

    @Test func finishedSessionsLeaveThePillOnceSeenAndYieldToWorkingOnes() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", cwd: "/one", prompt: "x"))
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(store.pillStatus(for: DisplaySettings())?.text == "one finished")

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "b", cwd: "/two", prompt: "y"))
        #expect(store.pillStatus(for: DisplaySettings())?.text == "two")
        store.apply(HookEvent(kind: .sessionEnd, sessionID: "b"))
        #expect(store.pillStatus(for: DisplaySettings())?.text == "one finished")

        store.isScreenVisible = true
        store.isScreenVisible = false
        #expect(store.pillStatus(for: DisplaySettings()) == nil)
        #expect(store.sessions.count == 1)

        store.isScreenVisible = true
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "again"))
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        store.isScreenVisible = false
        #expect(store.pillStatus(for: DisplaySettings()) == nil)

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "once more"))
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(store.pillStatus(for: DisplaySettings())?.text == "one finished")
    }

    @Test func remoteSessionsShowTheirHostAndGoUnreachableWithoutUpdates() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let store = AgentSessionStore(now: { clock }, localHost: { "MacBook" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "local", cwd: "/one", prompt: "x", host: "macbook"))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "remote", cwd: "/two", prompt: "y", host: "devbox"))
        #expect(store.sessions.map(\.isRemote) == [true, false])
        #expect(store.pillStatus(for: DisplaySettings())?.text == "2 agents working")

        clock = clock.addingTimeInterval(AgentSessionStore.unreachableTimeout + 1)
        store.markUnreachableSessions()
        #expect(store.sessions.map(\.isUnreachable) == [true, false])
        #expect(store.pillStatus(for: DisplaySettings())?.text == "one")

        store.apply(HookEvent(kind: .preToolUse, sessionID: "remote", toolName: "Read"))
        #expect(store.sessions[0].isUnreachable == false)
        store.apply(HookEvent(kind: .stop, sessionID: "remote"))
        clock = clock.addingTimeInterval(AgentSessionStore.unreachableTimeout + 1)
        store.markUnreachableSessions()
        #expect(store.sessions[0].isUnreachable == false)
    }

    @Test func sessionsStayHiddenUntilTheirFirstActivity() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let started = clock
        let store = AgentSessionStore(now: { clock })
        store.apply(HookEvent(kind: .sessionStart, sessionID: "s", cwd: "/p/proj", title: "Spare"))
        store.apply(HookEvent(kind: .notification, sessionID: "s", notificationType: "idle_prompt"))
        store.apply(HookEvent(kind: .notification, sessionID: "s", message: "Authentication successful", notificationType: "auth_success"))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", prompt: "<task-notification>done</task-notification>"))
        #expect(store.sessions.isEmpty)
        #expect(store.pillStatus(for: DisplaySettings()) == nil)

        clock = clock.addingTimeInterval(30)
        store.apply(HookEvent(kind: .preToolUse, sessionID: "s", toolName: "Read"))
        #expect(store.sessions.map(\.id) == ["s"])
        #expect(store.sessions[0].startedAt == started)
        #expect(store.sessions[0].displayName == "Spare")
        #expect(store.sessions[0].projectName == "proj")

        store.apply(HookEvent(kind: .sessionStart, sessionID: "ended", cwd: "/p"))
        store.apply(HookEvent(kind: .sessionEnd, sessionID: "ended"))
        store.apply(HookEvent(kind: .notification, sessionID: "ended", message: "Pick one", notificationType: "elicitation_dialog"))
        #expect(store.sessions.first { $0.id == "ended" }?.cwd == nil)
    }

    @Test func hiddenSessionsOfExitedProcessesAreForgotten() {
        let store = AgentSessionStore(localHost: { "mac" })
        store.apply(HookEvent(kind: .sessionStart, sessionID: "spare", cwd: "/p/spare", host: "mac", pid: 90))
        store.removeExitedSessions { _ in false }
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "spare", prompt: "late", host: "mac"))
        #expect(store.sessions.first?.cwd == nil)
    }

    @Test func aClaudeProcessOnlyKeepsItsLatestSession() {
        let store = AgentSessionStore(localHost: { "mac" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "startup", cwd: "/p", prompt: "a", host: "mac", pid: 42))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "other-host", cwd: "/p", prompt: "b", host: "devbox", pid: 42))
        store.apply(HookEvent(kind: .sessionStart, sessionID: "resumed", cwd: "/p", host: "mac", pid: 42))
        #expect(store.sessions.map(\.id) == ["other-host"])

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "resumed", prompt: "go", host: "mac", pid: 42))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "resumed", toolName: "WebSearch", host: "mac", pid: 42))
        #expect(store.sessions.map(\.id) == ["resumed", "other-host"])
        store.apply(HookEvent(kind: .sessionStart, sessionID: "after-backgrounding", cwd: "/p", host: "mac", pid: 42))
        #expect(store.sessions.map(\.id) == ["other-host"])

        store.apply(HookEvent(kind: .sessionStart, sessionID: "fork-spare", cwd: "/p", host: "mac", pid: 50))
        store.apply(HookEvent(kind: .sessionStart, sessionID: "fork", cwd: "/p", source: "fork", host: "mac", pid: 50))
        store.apply(HookEvent(kind: .sessionStart, sessionID: "late-spare", cwd: "/p", host: "mac", pid: 50))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "fork", toolName: "Read", host: "mac", pid: 50))
        #expect(store.sessions.map(\.id) == ["fork", "other-host"])
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "late-spare", prompt: "revived", host: "mac", pid: 51))
        #expect(store.sessions.first { $0.id == "late-spare" }?.cwd == nil)

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "busy", prompt: "x", host: "mac", pid: 60))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "sibling", toolName: "Read", host: "mac", pid: 60))
        #expect(store.sessions.contains { $0.id == "busy" })

        store.apply(HookEvent(kind: .sessionStart, sessionID: "codex-a", cwd: "/p", agent: .codex, host: "mac", pid: 70))
        store.apply(HookEvent(kind: .sessionStart, sessionID: "codex-b", cwd: "/p", agent: .codex, host: "mac", pid: 70))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "codex-a", prompt: "x", agent: .codex, host: "mac", pid: 70))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "codex-b", prompt: "y", agent: .codex, host: "mac", pid: 70))
        #expect(store.sessions.contains { $0.id == "codex-a" } && store.sessions.contains { $0.id == "codex-b" })
    }

    @Test func forkedAndResumedSessionsShowTheirLastPrompt() async throws {
        let store = AgentSessionStore(localHost: { "mac" }, lastPrompt: { $0 == "/t/bg.jsonl" ? "Research something on the web\nand ask me" : "unexpected read" })
        store.apply(HookEvent(kind: .sessionStart, sessionID: "bg", cwd: "/p", transcriptPath: "/t/bg.jsonl", source: "fork", host: "mac", pid: 7))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "bg", toolName: "Read", host: "mac", pid: 7))
        try await waitUntil { store.sessions.first { $0.id == "bg" }?.task != nil }
        #expect(store.sessions.first { $0.id == "bg" }?.task == "Research something on the web")

        store.apply(HookEvent(kind: .sessionStart, sessionID: "hidden-bg", cwd: "/p", transcriptPath: "/t/bg.jsonl", source: "fork", host: "mac", pid: 11))
        try await waitUntil { store.snapshot().hiddenSessions.first { $0.id == "hidden-bg" }?.task != nil }
        store.apply(HookEvent(kind: .preToolUse, sessionID: "hidden-bg", toolName: "Read", host: "mac", pid: 11))
        #expect(store.sessions.first { $0.id == "hidden-bg" }?.task == "Research something on the web")

        store.apply(HookEvent(kind: .sessionStart, sessionID: "fresh", cwd: "/p", transcriptPath: "/t/fresh.jsonl", source: "startup", host: "mac", pid: 8))
        store.apply(HookEvent(kind: .sessionStart, sessionID: "remote", cwd: "/p", transcriptPath: "/t/remote.jsonl", source: "resume", host: "devbox", pid: 9))
        store.apply(HookEvent(kind: .sessionStart, sessionID: "prompted", cwd: "/p", transcriptPath: "/t/prompted.jsonl", source: "resume", host: "mac", pid: 10))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "prompted", prompt: "newer prompt", host: "mac", pid: 10))
        try await Task.sleep(for: .milliseconds(100))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "fresh", toolName: "Read", host: "mac", pid: 8))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "remote", toolName: "Read", host: "devbox", pid: 9))
        #expect(store.sessions.first { $0.id == "fresh" }?.task == nil)
        #expect(store.sessions.first { $0.id == "remote" }?.task == nil)
        #expect(store.sessions.first { $0.id == "prompted" }?.task == "newer prompt")
    }

    @Test func readsTheLastRealPromptFromATranscript() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "transcript-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try """
        {"type":"user","message":{"role":"user","content":"first prompt"}}
        {"type":"user","message":{"role":"user","content":[{"type":"text","text":"Research something on the web"}]}}
        {"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"ok"}]}}
        {"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"42"}]}}
        {"type":"user","isMeta":true,"message":{"role":"user","content":"Caveat"}}
        {"type":"user","isSidechain":true,"message":{"role":"user","content":"subagent prompt"}}
        {"type":"user","message":{"role":"user","content":"<command-name>/model</command-name>"}}
        {"type":"user","message":{"role":"user","content":"[Request interrupted by user]"}}
        {"type":"user","isCompactSummary":true,"isVisibleInTranscriptOnly":true,"message":{"role":"user","content":"This session is being continued from a previous conversation"}}
        {"type":"ai-title","aiTitle":"Web research question"}

        """.write(to: url, atomically: true, encoding: .utf8)
        #expect(TranscriptReader.lastPrompt(at: url.path) == "Research something on the web")
        #expect(TranscriptReader.lastPrompt(at: "/nonexistent/transcript.jsonl") == nil)
    }

    @Test func localSessionsDisappearOnceTheirAgentProcessExits() async throws {
        let store = AgentSessionStore(localHost: { "mac" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "alive", prompt: "a", host: "mac", pid: 10))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "remote", prompt: "b", host: "devbox", pid: 11))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "unknown", prompt: "c", host: "mac"))
        let reply = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "exited", toolName: "Bash", toolInput: .object(["command": .string("ls")]), host: "mac", pid: 12)) }
        try await waitUntil { store.sessions.first?.pendingRequests.isEmpty == false }

        store.removeExitedSessions { $0 == 10 }
        #expect(await reply.value == .empty)
        #expect(Set(store.sessions.map(\.id)) == ["alive", "remote", "unknown"])
        #expect(ProcessMonitor.isRunning(getpid()))
    }

    @Test func questionsAreWithdrawnWhenTheMainAgentMovesOn() async throws {
        let store = AgentSessionStore()
        let question: JSONValue = .object(["questions": .array([.object(["question": .string("Color?"), "options": .array([.object(["label": .string("Red")])])])])])
        let first = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "AskUserQuestion", toolInput: question)) }
        try await waitUntil { store.sessions.first?.pendingRequests.count == 1 }

        store.apply(HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Read", agentType: "Explore", agentID: "explore-1"))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "a", toolName: "AskUserQuestion", toolInput: question))
        #expect(store.sessions[0].pendingRequests.count == 1)
        store.apply(HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Bash"))
        #expect(await first.value == .empty)
        #expect(store.sessions[0].pendingRequests.isEmpty)
        #expect(store.sessions[0].state == .working)

        let second = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "AskUserQuestion", toolInput: question)) }
        try await waitUntil { store.sessions.first?.pendingRequests.count == 1 }
        let reformatted: JSONValue = .object(["questions": .array([.object(["question": .string("Color?"), "multiSelect": .bool(false), "options": .array([.object(["label": .string("Red")])])])]), "answers": .object(["Color?": .string("Red")])])
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "AskUserQuestion", toolInput: reformatted))
        #expect(await second.value == .empty)
        #expect(store.sessions[0].pendingRequests.isEmpty)
    }

    @Test func backgroundWorkKeepsTheSessionWaitingUntilItsNotificationArrives() {
        let store = AgentSessionStore()
        var alerts: [AgentSessionStore.Alert] = []
        store.onAlert = { alerts.append($0) }
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "Fix CI"))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Bash", toolInput: .object(["command": .string("gh run watch"), "description": .string("Watch the CI run")]), toolUseID: "toolu_1", toolResponse: ToolResponse(backgroundTaskID: "b1")))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Agent", toolInput: .object(["description": .string("Review the diff")]), toolUseID: "toolu_2", toolResponse: ToolResponse(status: "async_launched", agentID: "a1")))
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(store.sessions[0].state == .waiting)
        #expect(store.pillStatus(for: DisplaySettings())?.priority == .info)
        #expect(BackgroundTask.label(for: store.sessions[0].backgroundTasks) == "Waiting on 2 background tasks")
        #expect(alerts.isEmpty)
        store.apply(HookEvent(kind: .notification, sessionID: "a", notificationType: "idle_prompt"))
        #expect(store.sessions[0].state == .waiting)

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "<task-notification>\n<task-id>b1</task-id>\n<status>completed</status>\n</task-notification>"))
        #expect(store.sessions[0].state == .working)
        #expect(store.sessions[0].task == "Fix CI")
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(BackgroundTask.label(for: store.sessions[0].backgroundTasks) == "Waiting for agent: Review the diff")

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "<task-notification>\n<task-id>other</task-id>\n<tool-use-id>toolu_2</tool-use-id>\n<status>failed</status>\n</task-notification>"))
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(store.sessions[0].state == .done)
        #expect(alerts == [.finished(store.sessions[0])])
    }

    @Test func agentsThatWaitForTasksInT3CodeArentDone() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var time = start
        let store = AgentSessionStore(now: { time }, appPID: { _ in 1 }, lastPrompt: { _ in nil })
        var alerts: [AgentSessionStore.Alert] = []
        store.onAlert = { alerts.append($0) }
        func apply(_ kind: HookEvent.Kind, _ prompt: String? = nil, isFromT3: Bool = false, tasks: [BackgroundTask] = []) {
            time += 60
            var event = HookEvent(kind: kind, sessionID: "a", prompt: prompt, terminal: .t3Code, pid: 10)
            event.isPromptFromT3 = isFromT3
            event.t3Tasks = tasks
            event.runningTasks = tasks.isEmpty ? [] : [BackgroundTask(id: "b", label: "Waiting: build")]
            store.apply(event)
        }
        let review = BackgroundTask(id: "r", label: "Waiting for agent: Review")
        apply(.userPromptSubmit, "Ship it")
        apply(.stop, tasks: [review])
        #expect(store.sessions[0].state == .waiting)

        // T3 Code ends the idle agent, and starts it again for the result.
        apply(.sessionEnd)
        store.removeExitedSessions { $0 == 1 }
        #expect(store.sessions.map(\.state) == [.waiting])
        #expect(store.sessions[0].line?.text == review.label)
        apply(.sessionStart)
        #expect(store.sessions[0].state == .waiting)
        apply(.userPromptSubmit, "Delegated task \"Review\" [completed]", isFromT3: true)
        #expect(store.sessions[0].state == .working)
        // Another result that comes while the agent works.
        apply(.userPromptSubmit, "Delegated task \"Test\" [completed]", isFromT3: true)
        #expect(store.sessions[0].task == "Ship it")
        #expect(store.sessions[0].turnStartedAt == start + 60)
        #expect(alerts.isEmpty)
        apply(.stop)
        #expect(store.sessions[0].state == .done)
        #expect(alerts == [.finished(store.sessions[0])])

        // The user writes while the agent waits, and T3 Code quits before it is done.
        apply(.stop, tasks: [review])
        apply(.userPromptSubmit, "Fix the README, too")
        #expect(store.sessions[0].turnStartedAt == time)
        apply(.sessionEnd)
        #expect(store.sessions.isEmpty)
    }

    @Test func backgroundTasksEndWhenStoppedAndIgnoreSubagentsAndForegroundTools() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "go"))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Bash", toolInput: .object(["command": .string("swift test")]), toolResponse: ToolResponse()))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Bash", toolInput: .object(["command": .string("sleep 9")]), toolResponse: ToolResponse(backgroundTaskID: "b0"), agentID: "sub"))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Monitor", toolInput: .object(["description": .string("wait for review")]), toolResponse: ToolResponse(taskID: "m1")))
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(store.sessions[0].backgroundTasks.map(\.label) == ["Monitoring: wait for review"])

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "stop it"))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "TaskStop", toolInput: .object(["task_id": .string("m1")])))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "ScheduleWakeup", toolInput: .object(["delaySeconds": .number(600)]), toolResponse: ToolResponse(scheduledFor: 1_791_036_960_000)))
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(store.sessions[0].state == .waiting)
        #expect(store.sessions[0].backgroundTasks.map(\.id) == [BackgroundTask.wakeUpID])
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "check CI"))
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(store.sessions[0].state == .done)
    }

    @Test func backgroundAgentsKeepTheSessionWaitingUntilTheirFinalNotification() {
        var now = Date(timeIntervalSince1970: 1_000)
        let store = AgentSessionStore(now: { now }, lastPrompt: { _ in nil })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "go"))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Agent", toolResponse: ToolResponse(status: "async_launched", agentID: "a1")))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "ScheduleWakeup", toolResponse: ToolResponse(scheduledFor: 1_600_000)))
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Read", agentType: "general-purpose", agentID: "a1"))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Read", agentType: "general-purpose", agentID: "a1"))
        #expect(store.sessions[0].state == .waiting)

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "<task-notification>\n<task-id>a1</task-id>\n<summary>Agent was resumed by the user</summary>\n</task-notification>"))
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(store.sessions[0].backgroundTasks.map(\.id) == ["a1", BackgroundTask.wakeUpID])

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "<task-notification>\n<task-id>a1</task-id>\n<status>completed</status>\n</task-notification>"))
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(store.sessions[0].backgroundTasks.map(\.id) == [BackgroundTask.wakeUpID])
        now = Date(timeIntervalSince1970: 1_700)
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "check CI"))
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(store.sessions[0].state == .done)
    }

    @Test func findsFinishedTasksInATranscript() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "transcript-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try #"""
        {"type":"queue-operation","operation":"enqueue","content":"<task-notification>\n<task-id>b1</task-id>\n<tool-use-id>toolu_1</tool-use-id>\n<status>completed</status>\n</task-notification>"}
        {"type":"queue-operation","operation":"enqueue","content":"<task-notification>\n<task-id>a1</task-id>\n<summary>Agent was resumed</summary>\n</task-notification>"}
        {"type":"user","message":{"role":"user","content":"<task-notification>\n<task-id>other</task-id>\n<tool-use-id>toolu_3</tool-use-id>\n<status>killed</status>\n</task-notification>"}}
        """#.write(to: url, atomically: true, encoding: .utf8)
        let tasks = [BackgroundTask(id: "b1", label: ""), BackgroundTask(id: "a1", label: ""), BackgroundTask(id: "m1", toolUseID: "toolu_3", label: ""), BackgroundTask(id: "x", label: "")]
        #expect(Set(TranscriptReader.finishedTasks(at: url.path, among: tasks)) == ["b1", "m1"])
        #expect(TranscriptReader.finishedTasks(at: "/nonexistent/transcript.jsonl", among: tasks).isEmpty)
    }

    @Test func notificationsAlreadyInTheTranscriptFinishTheWaitAfterStop() async throws {
        let store = AgentSessionStore(lastPrompt: { _ in nil }, finishedTasks: { path, tasks in path == "/t/a.jsonl" ? tasks.map(\.id) : [] })
        var alerts: [AgentSessionStore.Alert] = []
        store.onAlert = { alerts.append($0) }
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", transcriptPath: "/t/a.jsonl", prompt: "go"))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Bash", toolResponse: ToolResponse(backgroundTaskID: "b1")))
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(store.sessions[0].state == .waiting)
        try await waitUntil { store.sessions[0].state == .done }
        #expect(store.sessions[0].backgroundTasks.isEmpty)
        #expect(alerts.count == 1)
    }

    func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
    }

    @Test func thePillRingCountsSessionsByState() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "working", prompt: "a"))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "done", prompt: "b"))
        store.apply(HookEvent(kind: .stop, sessionID: "done"))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "second-done", prompt: "c"))
        store.apply(HookEvent(kind: .stop, sessionID: "second-done"))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "interrupted", prompt: "d"))
        store.markInterrupted("interrupted")
        #expect(store.pillStatus(for: DisplaySettings())?.ring?.segments == [
            .init(value: 1, tint: SessionColors.workingTint),
            .init(value: 2, tint: SessionColors.finishedTint),
            .init(value: 1, tint: SessionColors.idleTint),
        ])

        store.apply(HookEvent(kind: .notification, sessionID: "working", message: "Pick one", notificationType: "elicitation_dialog"))
        #expect(store.pillStatus(for: DisplaySettings())?.priority == .attention)
        #expect(store.pillStatus(for: DisplaySettings())?.ring?.segments.first == .init(value: 1, tint: SessionColors.attentionTint))
    }

    @Test func finishedT3CodeSessionsStayAfterTheirAgentEndsUntilTheAppQuits() {
        var time = Date(timeIntervalSinceReferenceDate: 0)
        var app: Int32? = 1
        let store = AgentSessionStore(now: { time }, appPID: { $0 == "com.t3tools.t3code" ? app : nil })
        func apply(_ kind: HookEvent.Kind, _ id: String, pid: Int32, terminal: String = "com.t3tools.t3code") {
            store.apply(HookEvent(kind: kind, sessionID: id, prompt: "go", agent: .codex, terminal: TerminalApp(identifier: terminal), pid: pid))
        }
        for id in ["ended", "exited", "stopped"] { apply(.userPromptSubmit, id, pid: 10) }
        apply(.userPromptSubmit, "terminal", pid: 10, terminal: "ghostty")
        for id in ["ended", "exited"] { apply(.stop, id, pid: 10) }
        apply(.stop, "terminal", pid: 10, terminal: "ghostty")
        apply(.sessionEnd, "ended", pid: 10)
        #expect(store.sessions.count == 4)
        store.removeExitedSessions { $0 == 1 }
        #expect(store.sessions.map(\.id) == ["exited", "ended"])
        #expect(store.sessions.allSatisfy { $0.state == .done })

        apply(.userPromptSubmit, "ended", pid: 11)
        #expect(store.sessions.first { $0.id == "ended" }?.state == .working)
        time += AgentSessionStore.remoteExpiry
        store.removeExitedSessions { _ in true }
        #expect(store.sessions.map(\.id) == ["ended"])

        apply(.stop, "ended", pid: 11)
        store.removeExitedSessions { $0 == 1 }
        #expect(store.sessions.map(\.id) == ["ended"])
        app = nil
        store.removeExitedSessions { _ in false }
        #expect(store.sessions.isEmpty)
    }

    @Test func finishedSessionsOfT3CodeOnAnotherMachineStayAfterTheirAgentEndsUntilTheyExpire() {
        var time = Date(timeIntervalSinceReferenceDate: 0)
        let store = AgentSessionStore(now: { time }, localHost: { "mac" }, appPID: { _ in nil })
        func apply(_ kind: HookEvent.Kind, _ id: String, terminal: String = "com.t3tools.t3code") {
            store.apply(HookEvent(kind: kind, sessionID: id, prompt: "go", agent: .codex, host: "server", terminal: TerminalApp(identifier: terminal), pid: 10))
        }
        for id in ["ended", "failed", "stopped"] { apply(.userPromptSubmit, id) }
        apply(.userPromptSubmit, "terminal", terminal: "ghostty")
        apply(.stop, "ended")
        apply(.stopFailure, "failed")
        apply(.stop, "terminal", terminal: "ghostty")
        for id in ["ended", "failed", "stopped", "terminal"] { store.apply(HookEvent(kind: .sessionEnd, sessionID: id)) }
        #expect(store.sessions.map(\.id) == ["failed", "ended"])
        #expect(store.sessions.last?.state == .done)
        #expect(store.sessions.allSatisfy { $0.pid == nil })

        store.removeExitedSessions { _ in false }
        #expect(store.sessions.map(\.id) == ["failed", "ended"])
        time += AgentSessionStore.remoteExpiry
        store.removeExitedSessions { _ in false }
        #expect(store.sessions.isEmpty)
    }

    @Test func statusChangesAreAnnouncedOncePreferringAttention() {
        var announcer = StatusAnnouncer()
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", cwd: "/p/alpha", prompt: "go"))
        #expect(announcer.announcement(for: store.sessions) == nil)

        store.apply(HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Read"))
        #expect(announcer.announcement(for: store.sessions) == nil)

        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(announcer.announcement(for: store.sessions)?.text == "alpha finished")
        #expect(announcer.announcement(for: store.sessions) == nil)

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "b", cwd: "/p/beta", prompt: "go"))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "again"))
        _ = announcer.announcement(for: store.sessions)
        store.markInterrupted("a")
        #expect(announcer.announcement(for: store.sessions) == nil)

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "third"))
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        store.apply(HookEvent(kind: .notification, sessionID: "b", message: "Pick one", notificationType: "elicitation_dialog"))
        let announcement = announcer.announcement(for: store.sessions)
        #expect(announcement?.text == "beta · Pick one")
        #expect(announcement?.priority == .attention)

        store.apply(HookEvent(kind: .notification, sessionID: "b", notificationType: "idle_prompt"))
        #expect(store.sessions.first { $0.id == "b" }?.state == .needsAttention("Waiting for your input"))
        #expect(announcer.announcement(for: store.sessions) == nil)
    }

    @Test func thePillFollowsTheDisplaySettings() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", cwd: "/p/alpha", prompt: "go"))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "b", cwd: "/p/beta", prompt: "go"))
        store.apply(HookEvent(kind: .stop, sessionID: "b"))
        var display = DisplaySettings()
        #expect(store.pillStatus(for: display)?.ring != nil)

        display.pillContent = .summary
        #expect(store.pillStatus(for: display)?.ring == nil)
        #expect(store.pillStatus(for: display)?.text == "alpha")

        display.pillShowsWorking = false
        #expect(store.pillStatus(for: display)?.text == "beta finished")

        display.pillShowsFinished = false
        #expect(store.pillStatus(for: display) == nil)

        store.apply(HookEvent(kind: .notification, sessionID: "a", message: "Pick one", notificationType: "elicitation_dialog"))
        #expect(store.pillStatus(for: display)?.text == "alpha needs you")
        #expect(store.pillStatus(for: display)?.priority == .attention)
    }

    @Test func seenFinishedSessionsStayFinishedInTheRingUnlessTheyShouldTurnIdle() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "old", prompt: "a"))
        store.apply(HookEvent(kind: .stop, sessionID: "old"))
        store.isScreenVisible = true
        store.isScreenVisible = false
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "new", prompt: "b"))
        #expect(store.statusRing(keepingFinishedSessions: true).segments == [
            .init(value: 1, tint: SessionColors.workingTint),
            .init(value: 1, tint: SessionColors.finishedTint),
        ])
        #expect(store.statusRing(keepingFinishedSessions: false).segments == [
            .init(value: 1, tint: SessionColors.workingTint),
            .init(value: 1, tint: SessionColors.idleTint),
        ])

        var display = DisplaySettings()
        display.ringKeepsFinishedSessions = false
        #expect(store.pillStatus(for: display)?.ring == store.statusRing(keepingFinishedSessions: false))
    }

    @Test func thePillNamesSessionsByTitleWhenTheyHaveOne() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", cwd: "/p/proj", prompt: "hi"))
        store.apply(HookEvent(kind: .stop, sessionID: "a", cwd: "/p/proj"))
        #expect(store.pillStatus(for: DisplaySettings())?.text == "proj finished")
        store.apply(HookEvent(kind: .stop, sessionID: "a", cwd: "/p/proj", title: "islet-main"))
        #expect(store.pillStatus(for: DisplaySettings())?.text == "islet-main finished")
    }

    @Test func sessionsCarryTheirCurrentTitle() {
        let store = AgentSessionStore(now: { Date(timeIntervalSince1970: 1_000_000) }, localHost: { "MacBook" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", cwd: "/one", prompt: "x"))
        #expect(store.sessions[0].title == nil)
        store.apply(HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Read", title: "islet-main"))
        #expect(store.sessions[0].title == "islet-main")
        store.apply(HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Read", title: "renamed"))
        #expect(store.sessions[0].title == "renamed")
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(store.sessions[0].title == "renamed")
    }

    @Test func idlePromptsDoNotHidePendingRequests() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", cwd: "/p", prompt: "x"))
        store.apply(HookEvent(kind: .permissionRequest, sessionID: "s", toolName: "Bash", toolInput: .object(["command": .string("ls")])))
        store.apply(HookEvent(kind: .notification, sessionID: "s", notificationType: "idle_prompt"))
        #expect(store.sessions[0].state == .needsAttention("Wants to run ls"))
    }

    @Test func sessionsStayLocalWhenTheMacIsRenamedByTheNetwork() {
        var hostName = "MacBook"
        let store = AgentSessionStore(localHost: { hostName })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", cwd: "/p", prompt: "x", host: "macbook"))
        #expect(store.sessions[0].isRemote == false)

        hostName = "student-net-dock-418"
        store.apply(HookEvent(kind: .preToolUse, sessionID: "s", toolName: "Read", host: "student-net-dock-418"))
        #expect(store.sessions[0].isRemote == false)

        store.apply(HookEvent(kind: .preToolUse, sessionID: "s", toolName: "Read", host: "macbook"))
        #expect(store.sessions[0].isRemote == true)
    }

    @Test func alertsOnceWhenASessionNeedsAttentionOrFinishes() async {
        let store = AgentSessionStore()
        var alerts: [AgentSessionStore.Alert] = []
        store.onAlert = { alerts.append($0) }
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", cwd: "/p", prompt: "x"))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "s", toolName: "Read"))
        #expect(alerts.isEmpty)

        store.apply(HookEvent(kind: .notification, sessionID: "s", message: "Needs permission", notificationType: "permission_prompt"))
        store.apply(HookEvent(kind: .notification, sessionID: "s", message: "Waiting", notificationType: "elicitation_dialog"))
        #expect(alerts.count == 1)
        if case .needsAttention(let session) = alerts[0] {
            #expect(session.projectName == "p")
            #expect(session.state == .needsAttention("Needs permission"))
        } else {
            Issue.record("expected an attention alert")
        }

        store.apply(HookEvent(kind: .postToolUse, sessionID: "s", toolName: "Read"))
        store.apply(HookEvent(kind: .stop, sessionID: "s"))
        store.apply(HookEvent(kind: .stop, sessionID: "s"))
        #expect(alerts.count == 2)
        if case .finished(let session) = alerts[1] {
            #expect(session.task == "x")
        } else {
            Issue.record("expected a finished alert")
        }

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", prompt: "y"))
        store.apply(HookEvent(kind: .permissionRequest, sessionID: "s", toolName: "Bash", toolInput: .object(["command": .string("ls")])))
        #expect(alerts.count == 3)
        store.apply(HookEvent(kind: .permissionRequest, sessionID: "s", toolName: "Bash", toolInput: .object(["command": .string("pwd")])))
        #expect(alerts.count == 3)
    }

    @Test func multipleSessionsAreCountedAndNewestFirst() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", cwd: "/x/one", prompt: "one"))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "b", cwd: "/x/two", prompt: "two"))
        #expect(store.sessions.map(\.id) == ["b", "a"])
        #expect(store.pillStatus(for: DisplaySettings())?.text == "2 agents working")

        store.apply(HookEvent(kind: .notification, sessionID: "a", message: "Claude needs your permission", notificationType: "permission_prompt"))
        store.apply(HookEvent(kind: .permissionRequest, sessionID: "b", toolName: "Bash", toolInput: .object(["command": .string("rm -rf build")])))
        #expect(store.sessions.first { $0.id == "b" }?.state == .needsAttention("Wants to run rm -rf build"))
        #expect(store.pillStatus(for: DisplaySettings())?.text == "2 agents need you")

        store.dismiss("a")
        #expect(store.sessions.map(\.id) == ["b"])
    }

    @Test func permissionRequestsWaitForADecision() async throws {
        let store = AgentSessionStore()
        let event = HookEvent(kind: .permissionRequest, sessionID: "a", cwd: "/x/one", toolName: "Bash", toolInput: .object(["command": .string("rm -rf build")]))
        async let reply = store.handle(event)
        try await waitForPendingRequest(in: store)
        let request = try #require(store.sessions.first?.pendingRequest)
        #expect(request.kind == .permission(tool: "Bash", detail: "rm -rf build"))
        #expect(store.pillStatus(for: DisplaySettings())?.text == "one needs you")

        store.decide(request.id, .allow)
        #expect(await reply.body == #"{"hookSpecificOutput":{"decision":{"behavior":"allow"},"hookEventName":"PermissionRequest"}}"#)
        #expect(store.sessions.first?.pendingRequest == nil)
        #expect(store.sessions.first?.state == .working)

        async let denied = store.handle(event)
        try await waitForPendingRequest(in: store)
        store.decide(try #require(store.sessions.first?.pendingRequest?.id), .deny)
        #expect(await denied.body.contains(#""behavior":"deny""#))
        #expect(store.sessions.first?.activity == "Denied Bash")
    }

    @Test func alwaysAllowReturnsTheSuggestedRule() async throws {
        let store = AgentSessionStore()
        let suggestion: JSONValue = .object([
            "type": .string("addRules"),
            "rules": .array([.object(["toolName": .string("Bash"), "ruleContent": .string("ls -la /tmp")])]),
            "behavior": .string("allow"),
            "destination": .string("localSettings"),
        ])
        let event = HookEvent(
            kind: .permissionRequest,
            sessionID: "a",
            cwd: "/x/one",
            toolName: "Bash",
            toolInput: .object(["command": .string("ls -la /tmp")]),
            permissionSuggestions: [suggestion]
        )
        async let reply = store.handle(event)
        try await waitForPendingRequest(in: store)
        let request = try #require(store.sessions.first?.pendingRequest)
        #expect(request.alwaysAllowRule == suggestion)
        store.decide(request.id, .allowAlways)
        #expect(await reply.body.contains(#""updatedPermissions""#))
        #expect(store.sessions.first?.pendingRequest == nil)
        #expect(store.sessions.first?.state == .working)
        #expect(store.sessions.first?.activity == nil)
    }

    @Test func questionsAreAnsweredThroughUpdatedInput() async throws {
        let store = AgentSessionStore()
        let input: JSONValue = .object([
            "questions": .array([
                .object(["question": .string("Which framework?"), "header": .string("Framework"), "options": .array([.object(["label": .string("React"), "description": .string("Popular")]), .object(["label": .string("Vue")])]), "multiSelect": .bool(false)]),
            ]),
        ])
        async let reply = store.handle(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "AskUserQuestion", toolInput: input))
        try await waitForPendingRequest(in: store)
        let request = try #require(store.sessions.first?.pendingRequest)
        #expect(request.kind == .question([PendingRequest.Question(text: "Which framework?", header: "Framework", options: [.init(label: "React", description: "Popular"), .init(label: "Vue")])]))
        #expect(store.sessions.first?.state == .needsAttention("Has a question"))

        store.decide(request.id, .answers(["Which framework?": "Vue"]))
        let body = await reply.body
        let output = try #require(try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        let decision = try #require((output["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: Any])
        #expect(decision["behavior"] as? String == "allow")
        let updated = try #require(decision["updatedInput"] as? [String: Any])
        #expect((updated["questions"] as? [Any])?.count == 1)
        #expect(updated["answers"] as? [String: String] == ["Which framework?": "Vue"])
    }

    @Test func pendingRequestsAreWithdrawnWhenTheSessionMovesOn() async throws {
        let store = AgentSessionStore()
        let event = HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "Bash", toolInput: .object(["command": .string("ls")]))
        async let reply = store.handle(event)
        try await waitForPendingRequest(in: store)
        #expect(store.sessions.first?.pendingRequest != nil)

        store.apply(HookEvent(kind: .notification, sessionID: "a", message: "Claude needs your permission", notificationType: "permission_prompt"))
        #expect(store.sessions.first?.pendingRequest != nil)
        #expect(store.sessions.first?.state == .needsAttention("Wants to run ls"))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Grep", toolInput: .object(["pattern": .string("x")])))
        #expect(store.sessions.first?.pendingRequest != nil)

        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(await reply == .empty)
        #expect(store.sessions.first?.pendingRequest == nil)
        #expect(store.sessions.first?.state == .done)

        async let cancelled = store.handle(event)
        try await waitForPendingRequest(in: store)
        store.dismiss("a")
        #expect(await cancelled == .empty)

        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "again"))
        let task = Task { await store.handle(event) }
        try await waitForPendingRequest(in: store)
        #expect(store.sessions.first?.pendingRequest != nil)
        task.cancel()
        #expect(await task.value == .empty)
        let deadline = ContinuousClock.now + .seconds(2)
        while store.sessions.first?.pendingRequest != nil {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        #expect(store.sessions.first?.state == .interrupted)
    }

    @Test func interruptedTurnsLeaveTheWorkingStateUntilTheAgentContinues() async throws {
        let store = AgentSessionStore()
        var alerts: [AgentSessionStore.Alert] = []
        store.onAlert = { alerts.append($0) }
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", cwd: "/p", prompt: "x"))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Read"))
        store.markInterrupted("a")
        #expect(store.sessions[0].state == .interrupted)
        #expect(store.sessions[0].activity == nil)
        #expect(store.pillStatus(for: DisplaySettings()) == nil)
        #expect(alerts.isEmpty)

        store.apply(HookEvent(kind: .notification, sessionID: "a", notificationType: "idle_prompt"))
        #expect(store.sessions[0].state == .interrupted)
        #expect(alerts.isEmpty)

        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Read"))
        #expect(store.sessions[0].state == .interrupted)
        store.apply(HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Read"))
        #expect(store.sessions[0].state == .working)

        let reply = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "Bash", toolInput: .object(["command": .string("ls")]))) }
        try await waitForPendingRequest(in: store)
        store.markInterrupted("a")
        #expect(await reply.value == .empty)
        #expect(store.sessions[0].pendingRequests.isEmpty)
        #expect(store.sessions[0].state == .interrupted)

        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        store.markInterrupted("a")
        #expect(store.sessions[0].state == .done)
        store.markInterrupted("unknown")
    }

    @Test func requestsThatTimeOutKeepAskingForAttention() async throws {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let store = AgentSessionStore(now: { clock })
        let task = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "Bash", toolInput: .object(["command": .string("ls")]))) }
        try await waitForPendingRequest(in: store)
        clock += TimeInterval(HookServer.replyTimeout.components.seconds)
        task.cancel()
        #expect(await task.value == .empty)
        let deadline = ContinuousClock.now + .seconds(2)
        while store.sessions.first?.pendingRequest != nil {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        #expect(store.sessions[0].state == .needsAttention("Waiting for your answer"))
    }

    @Test func aLostConnectionToARemoteAgentLeavesItsPromptOpen() async throws {
        let store = AgentSessionStore(localHost: { "mac" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s1", prompt: "go", host: "devbox"))
        let reply = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "s1", toolName: "Bash", host: "devbox")) }
        try await waitForPendingRequest(in: store)
        reply.cancel()
        #expect(await reply.value == .empty)
        #expect(store.sessions[0].state == .needsAttention("Waiting for your answer"))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "s1", toolName: "Bash", host: "devbox"))
        #expect(store.sessions[0].state == .working)
    }

    @Test func aDevServerDoesNotKeepThePromptOfAStoppedSubagentOpen() async throws {
        let store = AgentSessionStore(localHost: { "mac" })
        let server = try JSONDecoder().decode(HookEvent.self, from: Data(#"{"session_id":"s1","hook_event_name":"Stop","background_tasks":[{"id":"b1","type":"shell","description":"dev server"}]}"#.utf8))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s1", prompt: "Start the server", host: "devbox"))
        store.apply(server)
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s1", prompt: "Explore", host: "devbox"))
        let reply = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "s1", toolName: "Bash", agentID: "explore-1", host: "devbox")) }
        try await waitForPendingRequest(in: store)
        reply.cancel()
        #expect(await reply.value == .empty)
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s1", prompt: "Something else", host: "devbox"))
        #expect(store.sessions[0].state == .working)
        store.apply(server)
        #expect(store.sessions[0].state == .done)
    }

    @Test func aStoppedCodexTurnStaysStoppedWhileItsSubagentsGoOn() async throws {
        let store = AgentSessionStore()
        let make: JSONValue = .object(["command": .string("make")])
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "c", prompt: "Build it", agent: .codex))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "c", toolName: "Bash", toolInput: make, agentID: "sub", agent: .codex))
        store.markInterrupted("c")
        store.apply(HookEvent(kind: .preToolUse, sessionID: "c", toolName: "Bash", toolInput: make, agentID: "sub", agent: .codex))
        #expect(store.sessions[0].state == .interrupted)

        let reply = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "c", toolName: "Bash", toolInput: make, agentID: "sub", agent: .codex)) }
        try await waitForPendingRequest(in: store)
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "c", prompt: "Go on", agent: .codex))
        store.apply(HookEvent(kind: .stop, sessionID: "c", agent: .codex))
        store.decide(try #require(store.sessions[0].pendingRequest).id, .allow)
        #expect(await reply.value != .empty)
    }

    @Test func aRetriedCallIsNotTakenForTheOneThatWasDenied() {
        let store = AgentSessionStore()
        let push: JSONValue = .object(["command": .string("git push")])
        for id in ["c1", "c2"] {
            store.apply(HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Bash", toolInput: push, toolUseID: id))
            store.apply(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "Bash", toolInput: push, permissionMode: "auto"))
            #expect(store.sessions[0].askingCalls.map(\.id) == [id])
            store.closeRequests(answeredIn: "a", calls: [id])
            #expect(store.sessions[0].state == .working)
        }
    }

    @Test func aPromptInTheTerminalStaysWhileACallNextToItRuns() {
        let store = AgentSessionStore()
        func apply(_ kind: HookEvent.Kind, page: String, id: String? = nil) {
            store.apply(HookEvent(kind: kind, sessionID: "a", transcriptPath: "/nonexistent.jsonl", toolName: "WebFetch", toolInput: .object(["url": .string(page)]), toolUseID: id, permissionMode: "auto"))
        }
        apply(.preToolUse, page: "a.com", id: "c1")
        apply(.permissionRequest, page: "a.com")
        apply(.preToolUse, page: "b.com", id: "c2")
        apply(.postToolUse, page: "b.com", id: "c2")
        #expect(store.sessions[0].state == .needsAttention("Wants to fetch a.com"))
        store.closeRequests(answeredIn: "a", calls: ["c1"])
        #expect(store.sessions[0].state == .working)
    }

    @Test func aQuestionFromPiStaysWhileAToolNextToItFinishes() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "p", prompt: "Set up the project", agent: .pi))
        store.apply(HookEvent(kind: .notification, sessionID: "p", message: "Which database?", notificationType: "elicitation_dialog", agent: .pi))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "p", toolName: "Bash", agent: .pi))
        #expect(store.sessions[0].state == .needsAttention("Which database?"))
        store.apply(HookEvent(kind: .elicitationResult, sessionID: "p", agent: .pi))
        #expect(store.sessions[0].state == .working)
    }

    @Test func aPromptWithADescriptionBelongsToTheCallThatStartedWithoutOne() {
        let store = AgentSessionStore()
        let push: JSONValue = .object(["command": .string("git push")])
        let described: JSONValue = .object(["command": .string("git push"), "description": .string("Do you want to push?")])
        store.apply(HookEvent(kind: .preToolUse, sessionID: "s1", toolName: "Bash", toolInput: .object(["command": .string("ls")]), toolUseID: "c0", agent: .codex))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "s1", toolName: "Bash", toolInput: push, toolUseID: "c1", agent: .codex))
        store.apply(HookEvent(kind: .permissionRequest, sessionID: "s1", toolName: "Bash", toolInput: described, agent: .codex))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "s1", toolName: "Bash", toolInput: .object(["command": .string("ls")]), toolUseID: "c0", agent: .codex))
        #expect(store.sessions[0].state == .needsAttention("Do you want to push?"))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "s1", toolName: "Bash", toolInput: push, toolUseID: "c1", agent: .codex))
        #expect(store.sessions[0].state == .working)
    }

    @Test func toolResultsWithdrawTheExactRequestBeforeASimilarOne() async throws {
        let store = AgentSessionStore()
        let whole: JSONValue = .object(["file_path": .string("/a")])
        let partial: JSONValue = .object(["file_path": .string("/a"), "limit": .number(10)])
        let first = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "Read", toolInput: whole)) }
        try await waitForPendingRequest(in: store)
        let second = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "Read", toolInput: partial)) }
        try await waitForPendingRequest(in: store, count: 2)

        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Read", toolInput: partial))
        #expect(await second.value == .empty)
        #expect(store.sessions[0].pendingRequests.map(\.call.input) == [whole])
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(await first.value == .empty)
    }

    @Test func questionsAnsweredInTheTerminalAreWithdrawnWhenTheToolFinishes() async throws {
        let store = AgentSessionStore()
        let question: JSONValue = .object(["questions": .array([.object(["question": .string("Color?"), "options": .array([.object(["label": .string("Red")])])])])])
        let reply = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "AskUserQuestion", toolInput: question)) }
        try await waitForPendingRequest(in: store)

        guard case .object(var answered) = question else { return }
        answered["answers"] = .object(["Color?": .string("Red")])
        answered["annotations"] = .object([:])
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "AskUserQuestion", toolInput: .object(answered)))
        #expect(await reply.value == .empty)
        #expect(store.sessions[0].pendingRequests.isEmpty)
        #expect(store.sessions[0].state == .working)

        let bash = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "Bash", toolInput: .object(["command": .string("ls"), "description": .string("List")]))) }
        try await waitForPendingRequest(in: store)
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Bash", toolInput: .object(["command": .string("ls -la"), "description": .string("List")])))
        #expect(store.sessions[0].pendingRequests.count == 1)
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        #expect(await bash.value == .empty)
    }

    @Test func subagentWorkKeepsAPromptThatWaitsInTheTerminal() async throws {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let store = AgentSessionStore(now: { clock })
        let make: JSONValue = .object(["command": .string("make")])
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "Review"))
        let timedOut = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "Bash", toolInput: make, agentType: "Explore", agentID: "explore-1")) }
        try await waitForPendingRequest(in: store)
        clock += TimeInterval(HookServer.replyTimeout.components.seconds)
        timedOut.cancel()
        #expect(await timedOut.value == .empty)
        let deadline = ContinuousClock.now + .seconds(2)
        while store.sessions.first?.pendingRequest != nil {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }

        store.apply(HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Read", toolInput: .object(["file_path": .string("/x")]), agentType: "general-purpose", agentID: "general-1"))
        #expect(store.sessions[0].state == .needsAttention("Waiting for your answer"))
        #expect(store.pillStatus(for: DisplaySettings())?.priority == .attention)
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Bash", toolInput: make, agentType: "Explore", agentID: "explore-1"))
        #expect(store.sessions[0].state == .working)

        store.apply(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "ExitPlanMode", toolInput: .object(["plan": .string("# Plan")])))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Read", toolInput: .object(["file_path": .string("/y")]), agentType: "general-purpose", agentID: "general-1"))
        #expect(store.sessions[0].state == .needsAttention("Has a plan to approve"))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "ExitPlanMode", toolInput: .object(["plan": .string("# Plan")])))
        #expect(store.sessions[0].state == .working)

        let answered = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "Bash", toolInput: .object(["command": .string("ls")]), agentType: "Explore", agentID: "explore-1")) }
        try await waitForPendingRequest(in: store)
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Bash", toolInput: .object(["command": .string("ls")]), agentType: "Explore", agentID: "explore-1"))
        #expect(await answered.value == .empty)
        #expect(store.sessions[0].state == .working)
    }

    @Test func anAutoModePromptOfASubagentWaitsUntilThatSubagentContinues() {
        let store = AgentSessionStore()
        let remove: JSONValue = .object(["command": .string("rm -rf build")])
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "Clean up", permissionMode: "auto"))
        store.apply(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "Bash", toolInput: remove, permissionMode: "auto", agentType: "Explore", agentID: "explore-1"))
        #expect(store.sessions[0].state == .needsAttention("Wants to run rm -rf build"))
        store.apply(HookEvent(kind: .notification, sessionID: "a", message: "Claude needs your permission to use Bash", notificationType: "permission_prompt"))

        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Read", toolInput: .object(["file_path": .string("/x")]), agentType: "general-purpose", agentID: "general-1"))
        #expect(store.sessions[0].state == .needsAttention("Wants to run rm -rf build"))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Bash", toolInput: remove, agentType: "Explore", agentID: "explore-1"))
        #expect(store.sessions[0].state == .working)
    }

    @Test func mainThreadEventsOfAnAgentSessionEndAWaitInTheTerminal() {
        let store = AgentSessionStore()
        let plan: JSONValue = .object(["plan": .string("# Plan")])
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "Plan it", agentType: "planner"))
        store.apply(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "ExitPlanMode", toolInput: plan, agentType: "planner"))
        #expect(store.sessions[0].state.requiresAttention)
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "ExitPlanMode", toolInput: plan, agentType: "planner"))
        #expect(store.sessions[0].state == .working)

        store.apply(HookEvent(kind: .notification, sessionID: "a", message: "Claude needs your permission to use Edit", notificationType: "permission_prompt"))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Edit", toolInput: .object(["file_path": .string("/p/a.swift")]), agentType: "planner"))
        #expect(store.sessions[0].state == .working)
    }

    @Test func requestsLeftToTheTerminalWaitThere() async throws {
        let store = AgentSessionStore()
        let reply = Task { await store.handle(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "Bash", toolInput: .object(["command": .string("make")]))) }
        try await waitForPendingRequest(in: store)

        store.leavePendingRequestsToTerminal()

        #expect(await reply.value == .empty)
        #expect(store.sessions[0].pendingRequests.isEmpty)
        #expect(store.sessions[0].state == .needsAttention("Waiting for your answer"))
    }

    @Test func dismissedRemoteSessionsAreForgottenOnceTheyGoQuiet() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let store = AgentSessionStore(now: { clock }, localHost: { "mac" })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "r", prompt: "x", host: "devbox"))
        store.dismiss("r")

        clock += AgentSessionStore.remoteExpiry - 60
        store.apply(HookEvent(kind: .preToolUse, sessionID: "r", toolName: "Read", host: "devbox"))
        clock += 120
        store.removeExitedSessions { _ in false }
        #expect(store.snapshot().dismissed?.keys.contains("r") == true)
        #expect(store.sessions.isEmpty)

        clock += AgentSessionStore.remoteExpiry
        store.removeExitedSessions { _ in false }
        #expect(store.snapshot().dismissed?.isEmpty == true)
    }

    @Test func dismissalsSavedWithoutADateLastTheFullExpiry() throws {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let store = AgentSessionStore(now: { clock }, localHost: { "mac" })
        let saved = Data(#"{"sessions":[],"hiddenSessions":[],"dismissed":{"r":{"isRemote":true}}}"#.utf8)
        store.restore(try JSONDecoder().decode(SessionSnapshot.self, from: saved), isRunning: { _ in false })
        store.removeExitedSessions { _ in false }
        store.apply(HookEvent(kind: .preToolUse, sessionID: "r", toolName: "Read", host: "devbox"))
        #expect(store.sessions.isEmpty)

        clock += AgentSessionStore.remoteExpiry + 60
        store.removeExitedSessions { _ in false }
        #expect(store.snapshot().dismissed?.isEmpty == true)
    }

    func waitForPendingRequest(in store: AgentSessionStore, count: Int = 1) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while (store.sessions.first?.pendingRequests.count ?? 0) < count {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
    }

    @Test func concurrentRequestsAreQueuedAndAnsweredIndividually() async throws {
        let store = AgentSessionStore()
        let first = HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "Bash", toolInput: .object(["command": .string("ls")]))
        let second = HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "Edit", toolInput: .object(["file_path": .string("/x/a.swift")]))
        async let firstReply = store.handle(first)
        try await waitForPendingRequest(in: store)
        async let secondReply = store.handle(second)
        try await waitForPendingRequest(in: store, count: 2)
        let requests = try #require(store.sessions.first?.pendingRequests)
        #expect(requests.map(\.call.name) == ["Bash", "Edit"])
        #expect(store.sessions.first?.state == .needsAttention("Wants to run ls"))

        store.decide(UUID(), .allow)
        #expect(store.sessions.first?.pendingRequests.count == 2)

        store.decide(requests[1].id, .deny)
        #expect(await secondReply.body.contains("deny"))
        #expect(store.sessions.first?.pendingRequest?.call.name == "Bash")
        #expect(store.sessions.first?.state == .needsAttention("Wants to run ls"))

        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Bash", toolInput: .object(["command": .string("ls")])))
        #expect(await firstReply == .empty)
        #expect(store.sessions.first?.pendingRequests.isEmpty == true)
        #expect(store.sessions.first?.state == .working)
    }

    @Test func unsupportedToolsOnlyRaiseAttention() async throws {
        let store = AgentSessionStore()
        let reply = await store.handle(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "ExitPlanMode", toolInput: .object([:])))
        #expect(reply == .empty)
        #expect(store.sessions.first?.pendingRequests.isEmpty == true)
        #expect(store.sessions.first?.state == .needsAttention("Has a plan to approve"))
        let question = await store.handle(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "AskUserQuestion", toolInput: .object(["questions": .array([])])))
        #expect(question == .empty)
        #expect(store.sessions.first?.pendingRequests.isEmpty == true)
    }

    @Test func autoModePermissionRequestsAreAnsweredInTheTerminal() async {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "Fix the build"))
        let reply = await store.handle(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "Bash", toolInput: .object(["command": .string("rm -rf build")]), permissionMode: "auto"))
        #expect(reply == .empty)
        #expect(store.sessions.first?.pendingRequests.isEmpty == true)
        #expect(store.sessions.first?.state == .needsAttention("Wants to run rm -rf build"))
        store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Bash", toolInput: .object(["command": .string("rm -rf build")]), permissionMode: "auto"))
        #expect(store.sessions.first?.state == .working)
        let question = HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "AskUserQuestion", toolInput: .object(["questions": .array([.object(["question": .string("Which?"), "options": .array([.object(["label": .string("A")])])])])]), permissionMode: "auto")
        async let answer = store.handle(question)
        try? await waitForPendingRequest(in: store)
        #expect(store.sessions.first?.state == .needsAttention("Has a question"))
        store.decide(store.sessions.first!.pendingRequests[0].id, .answers(["Which?": "A"]))
        #expect(await answer != .empty)
        store.apply(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "ExitPlanMode", toolInput: .object([:]), permissionMode: "auto"))
        #expect(store.sessions.first?.state == .needsAttention("Has a plan to approve"))
    }

    @Test(arguments: [true, false]) func requestsCodexReviewsItselfNeedNoAttention(answersInTerminal: Bool) async {
        let store = AgentSessionStore()
        store.answersCodexPermissionsInTerminal = answersInTerminal
        var alerts: [AgentSessionStore.Alert] = []
        store.onAlert = { alerts.append($0) }
        let command: [String: JSONValue] = ["command": .string("npm install")]
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "c", prompt: "go", agent: .codex))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "c", toolName: "Bash", toolInput: .object(command), agent: .codex))
        let input = JSONValue.object(command.merging(["description": .string("Can I install the packages?")]) { $1 })
        let reply = await store.handle(HookEvent(kind: .permissionRequest, sessionID: "c", toolName: "Bash", toolInput: input, permissionMode: "auto", agent: .codex))
        #expect(reply == .empty)
        #expect(store.sessions[0].state == .working)
        #expect(store.sessions[0].activity == "$ npm install")
        #expect(alerts.isEmpty)
    }

    @Test func taskNotificationsNeitherWithdrawRequestsNorReviveDismissedSessions() async throws {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "Deploy"))
        async let reply = store.handle(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "Bash", toolInput: .object(["command": .string("make deploy")])))
        try await waitForPendingRequest(in: store)
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "<task-notification>done</task-notification>"))
        #expect(store.sessions.first?.pendingRequests.count == 1)
        #expect(store.sessions.first?.state.requiresAttention == true)
        store.decide(store.sessions.first!.pendingRequests[0].id, .allow)
        #expect(await reply != .empty)

        store.dismiss("a")
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "<task-notification>done</task-notification>"))
        #expect(store.sessions.isEmpty)
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "Again"))
        #expect(store.sessions.count == 1)
    }

    @Test func subagentTaskNotificationsKeepTheOriginalTask() {
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "Review the plugin"))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Read", toolInput: .object(["file_path": .string("/p/Main.swift")]), agentType: "Explore"))
        #expect(store.sessions.first?.activity == "Explore: Read Main.swift")
        store.apply(HookEvent(kind: .stop, sessionID: "a"))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "a", prompt: "<task-notification>\n<task-id>abc</task-id>"))
        #expect(store.sessions.first?.task == "Review the plugin")
        #expect(store.sessions.first?.state == .working)
    }
}
