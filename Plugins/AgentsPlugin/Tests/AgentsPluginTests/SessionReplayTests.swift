import Foundation
import Testing
@testable import AgentsPlugin

/// Replays what the hooks of Claude Code 2.1.357 sent in real sessions, cut to the fields that Islet reads.
@MainActor
struct SessionReplayTests {
    private let store = AgentSessionStore()

    /// Returns the state after the last event.
    private func replay(_ events: String) throws -> AgentSession.State? {
        for event in events.split(separator: "\n") {
            store.apply(try HookEvent.decode(Data((#"{"session_id":"s","# + event.dropFirst()).utf8)))
        }
        return store.sessions.first?.state
    }

    @Test func aPromptOfABackgroundAgentOutlivesTheTurn() throws {
        #expect(try replay(#"""
        {"hook_event_name":"SessionStart","source":"startup"}
        {"hook_event_name":"UserPromptSubmit","prompt":"Build it"}
        {"hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"description":"Builder","run_in_background":true},"tool_use_id":"main_0"}
        {"hook_event_name":"PostToolUse","tool_name":"Agent","tool_input":{"description":"Builder","run_in_background":true},"tool_use_id":"main_0","tool_response":{"isAsync":true,"status":"async_launched","agentId":"a1"}}
        {"hook_event_name":"PreToolUse","agent_id":"a1","agent_type":"general-purpose","tool_name":"Bash","tool_input":{"command":"touch one","description":"Build one"},"tool_use_id":"a1_0"}
        {"hook_event_name":"PermissionRequest","agent_id":"a1","agent_type":"general-purpose","tool_name":"Bash","tool_input":{"command":"touch one","description":"Build one"}}
        """#) == .needsAttention("Wants to Build one"))
        #expect(try replay(#"""
        {"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"echo hi","description":"Look around"},"tool_use_id":"main_1"}
        {"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"echo hi","description":"Look around"},"tool_use_id":"main_1","tool_response":{}}
        {"hook_event_name":"Stop","background_tasks":[{"id":"a1","type":"subagent","status":"running","description":"Builder","agent_type":"general-purpose"}]}
        """#) == .needsAttention("Wants to Build one"))
        #expect(try replay(#"""
        {"hook_event_name":"PostToolUse","agent_id":"a1","agent_type":"general-purpose","tool_name":"Bash","tool_input":{"command":"touch one","description":"Build one"},"tool_use_id":"a1_0","tool_response":{}}
        """#) == .waiting)
        #expect(try replay(#"""
        {"hook_event_name":"UserPromptSubmit","prompt":"<task-notification>\n<task-id>a1</task-id>\n<tool-use-id>main_0</tool-use-id>\n<status>completed</status>\n</task-notification>"}
        """#) == .working)
        #expect(try replay(#"{"hook_event_name":"Stop","background_tasks":[]}"#) == .done)
    }

    @Test func agentsSideBySideKeepTheirOwnPrompts() throws {
        #expect(try replay(#"""
        {"hook_event_name":"UserPromptSubmit","prompt":"Build it"}
        {"hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"description":"First"},"tool_use_id":"main_0"}
        {"hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"description":"Second"},"tool_use_id":"main_1"}
        {"hook_event_name":"PreToolUse","agent_id":"a2","agent_type":"general-purpose","tool_name":"Bash","tool_input":{"command":"touch two","description":"Build two"},"tool_use_id":"a2_0"}
        {"hook_event_name":"PreToolUse","agent_id":"a1","agent_type":"general-purpose","tool_name":"Bash","tool_input":{"command":"touch one","description":"Build one"},"tool_use_id":"a1_0"}
        {"hook_event_name":"PermissionRequest","agent_id":"a2","agent_type":"general-purpose","tool_name":"Bash","tool_input":{"command":"touch two","description":"Build two"}}
        {"hook_event_name":"PermissionRequest","agent_id":"a1","agent_type":"general-purpose","tool_name":"Bash","tool_input":{"command":"touch one","description":"Build one"}}
        """#) == .needsAttention("Wants to Build two"))
        #expect(try replay(#"""
        {"hook_event_name":"PostToolUse","agent_id":"a1","agent_type":"general-purpose","tool_name":"Bash","tool_input":{"command":"touch one","description":"Build one"},"tool_use_id":"a1_0","tool_response":{}}
        {"hook_event_name":"PostToolUse","tool_name":"Agent","tool_input":{"description":"First"},"tool_use_id":"main_0","tool_response":{"status":"completed","agentId":"a1"}}
        """#) == .needsAttention("Wants to Build two"))
        #expect(try replay(#"""
        {"hook_event_name":"PostToolUse","tool_name":"Agent","tool_input":{"description":"Second"},"tool_use_id":"main_1","tool_response":{"status":"completed","agentId":"a2"}}
        """#) == .working)
        #expect(try replay(#"{"hook_event_name":"Stop","background_tasks":[]}"#) == .done)
    }

    @Test func aServerInTheBackgroundOnlyHoldsUpTheTurnThatStartedIt() throws {
        #expect(try replay(#"""
        {"hook_event_name":"UserPromptSubmit","prompt":"Start the server"}
        {"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"npm run dev","description":"Start the dev server","run_in_background":true},"tool_use_id":"main_0"}
        {"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"npm run dev","description":"Start the dev server","run_in_background":true},"tool_use_id":"main_0","tool_response":{"backgroundTaskId":"b1"}}
        {"hook_event_name":"Stop","background_tasks":[{"id":"b1","type":"shell","status":"running","description":"Start the dev server","command":"npm run dev"}]}
        """#) == .waiting)
        #expect(try replay(#"""
        {"hook_event_name":"UserPromptSubmit","prompt":"And now?"}
        {"hook_event_name":"Stop","background_tasks":[{"id":"b1","type":"shell","status":"running","description":"Start the dev server","command":"npm run dev"}]}
        """#) == .done)
    }

    @Test func resumedAgentsAndTheShellsOfAgentsHoldUpTheTurn() throws {
        #expect(try replay(#"""
        {"hook_event_name":"UserPromptSubmit","prompt":"Go on"}
        {"hook_event_name":"PostToolUse","tool_name":"SendMessage","tool_input":{"to":"a1","message":"Please go on"},"tool_use_id":"main_0","tool_response":{"resumedAgentId":"a1"}}
        {"hook_event_name":"Stop","background_tasks":[{"id":"a1","type":"subagent","status":"running","description":"Builder","agent_type":"general-purpose"}]}
        """#) == .waiting)
        #expect(store.sessions.first?.backgroundTasks.map(\.label) == ["Waiting for agent: Builder"])
        #expect(try replay(#"""
        {"hook_event_name":"PostToolUse","agent_id":"a1","agent_type":"general-purpose","tool_name":"Bash","tool_input":{"command":"make","description":"Build it","run_in_background":true},"tool_use_id":"a1_0","tool_response":{"backgroundTaskId":"b1"}}
        {"hook_event_name":"UserPromptSubmit","prompt":"<task-notification>\n<task-id>a1</task-id>\n<status>completed</status>\n<summary>Agent \"Builder\" is waiting on its own background work</summary>\n</task-notification>"}
        {"hook_event_name":"Stop","background_tasks":[{"id":"b1","type":"shell","status":"running","description":"Build it","command":"make"}]}
        """#) == .waiting)
        #expect(store.sessions.first?.backgroundTasks.map(\.label) == ["Waiting: Build it"])
        #expect(try replay(#"""
        {"hook_event_name":"UserPromptSubmit","prompt":"<task-notification>\n<task-id>a1</task-id>\n<status>completed</status>\n<summary>Agent \"Builder\" finished</summary>\n</task-notification>"}
        {"hook_event_name":"Stop","background_tasks":[]}
        """#) == .done)
    }

    @Test func anAgentInAWorktreeDoesNotRenameTheSession() throws {
        #expect(try replay(#"""
        {"hook_event_name":"UserPromptSubmit","cwd":"/work/app","prompt":"Build it"}
        {"hook_event_name":"PreToolUse","cwd":"/work/app","tool_name":"Agent","tool_input":{"description":"Builder","isolation":"worktree"},"tool_use_id":"main_0"}
        {"hook_event_name":"PreToolUse","cwd":"/work/app/.claude/worktrees/agent-a1","agent_id":"a1","agent_type":"general-purpose","tool_name":"Bash","tool_input":{"command":"touch one"},"tool_use_id":"a1_0"}
        """#) == .working)
        #expect(store.sessions.first?.displayName == "app")
    }

    @Test func anAnsweredQuestionClosesBeforeTheNextPrompt() throws {
        #expect(try replay(#"""
        {"hook_event_name":"UserPromptSubmit","prompt":"Build it"}
        {"hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Which color?","header":"Color","options":[{"label":"Red","description":"r"},{"label":"Blue","description":"b"}],"multiSelect":false}]},"tool_use_id":"main_0"}
        {"hook_event_name":"PermissionRequest","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Which color?","header":"Color","options":[{"label":"Red","description":"r"},{"label":"Blue","description":"b"}],"multiSelect":false}]}}
        """#) == .needsAttention("Has a question"))
        #expect(try replay(#"""
        {"hook_event_name":"PostToolUse","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Which color?","header":"Color","options":[{"label":"Red","description":"r"},{"label":"Blue","description":"b"}],"multiSelect":false}],"answers":{"Which color?":"Red"}},"tool_use_id":"main_0","tool_response":{}}
        """#) == .working)
        #expect(try replay(#"""
        {"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"touch red","description":"Build red"},"tool_use_id":"main_1"}
        {"hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"touch red","description":"Build red"}}
        """#) == .needsAttention("Wants to Build red"))
    }
}
