import Testing
@testable import AgentsPlugin

struct ToolCallTests {
    @Test(arguments: [
        (ToolCall(name: "Bash", input: .object(["command": .string("rm -rf build")])), "Wants to run rm -rf build"),
        (ToolCall(name: "Bash", input: .object(["command": .string("curl a.com?b=c")])), "Wants to run curl a.com?b=c"),
        (ToolCall(name: "Bash", input: .object(["command": .string("git push"), "description": .string("Push the branch")])), "Wants to push the branch"),
        (ToolCall(name: "Bash", input: .object(["command": .string("ssh node1"), "description": .string("SSH into the node")])), "Wants to SSH into the node"),
        (ToolCall(name: "exec_command", input: .object(["command": .string("git push"), "description": .string("Do you want to push?")])), "Do you want to push?"),
        (ToolCall(name: "Edit", input: .object(["file_path": .string("/tmp/a.swift")])), "Wants to edit a.swift"),
        (ToolCall(name: "WebFetch", input: .object(["url": .string("https://a.com?b=c")])), "Wants to fetch https://a.com?b=c"),
        (ToolCall(name: "mcp__db__query"), "Wants to use mcp__db__query"),
        (ToolCall(name: "Task", input: .object(["description": .string("Look around")])), "Wants to start an agent"),
        (ToolCall(name: "ExitPlanMode"), "Has a plan to approve"),
        (ToolCall(name: "AskUserQuestion"), "Has a question"),
    ])
    func requestsSayWhatTheAgentWants(call: ToolCall, reason: String) {
        #expect(call.attentionReason == reason)
    }
}
