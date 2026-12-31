import Foundation
import IsletCore
import Testing
@testable import AgentsPlugin

@MainActor
struct TranscriptMonitorTests {
    static let interrupted = #"{"parentUuid":"a","isSidechain":false,"type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]},"uuid":"b"}"#
    static let deniedTool = #"{"isSidechain":false,"type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}"#
    static let assistantQuote = #"{"isSidechain":false,"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#
    static let promptQuote = #"{"isSidechain":false,"type":"user","message":{"role":"user","content":"Why does [Request interrupted by user] appear?"}}"#
    static let sidechain = #"{"isSidechain":true,"type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#
    static let codexInterrupted = #"{"timestamp":"2026-12-23T10:00:00.000Z","type":"event_msg","payload":{"type":"turn_aborted","turn_id":"t","root_turn_id":"t","reason":"interrupted","duration_ms":900}}"#
    static let codexReplaced = #"{"type":"event_msg","payload":{"type":"turn_aborted","turn_id":"t","reason":"replaced"}}"#
    static let progress = #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Working on it"}]}}"#

    @Test func recognizesOnlyTheAgentsOwnInterruptionEntries() {
        #expect(TranscriptMonitor.containsInterruption(Data((Self.progress + "\n" + Self.interrupted + "\n").utf8)))
        #expect(TranscriptMonitor.containsInterruption(Data((Self.deniedTool + "\n").utf8)))
        #expect(TranscriptMonitor.containsInterruption(Data((Self.codexInterrupted + "\n").utf8)))
        #expect(!TranscriptMonitor.containsInterruption(Data((Self.codexReplaced + "\n").utf8)))
        #expect(!TranscriptMonitor.containsInterruption(Data((Self.assistantQuote + "\n").utf8)))
        #expect(!TranscriptMonitor.containsInterruption(Data((Self.promptQuote + "\n").utf8)))
        #expect(!TranscriptMonitor.containsInterruption(Data((Self.sidechain + "\n").utf8)))
        #expect(!TranscriptMonitor.containsInterruption(Data("[Request interrupted by user] not json\n".utf8)))
    }

    @Test func reportsFailedCodexTurns() throws {
        let transcript = FileManager.default.temporaryDirectory.appending(path: "TranscriptMonitorTests.\(UUID().uuidString).jsonl")
        try Data().write(to: transcript)
        defer { try? FileManager.default.removeItem(at: transcript) }
        let store = AgentSessionStore()
        let monitor = TranscriptMonitor { store.markInterrupted($0) } onFailure: { store.apply($0) }
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "c", transcriptPath: transcript.path, prompt: "x", agent: .codex))
        monitor.track(store.sessions)

        let finished = #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"t","last_agent_message":"Done","error":null}}"#
        try Data((finished + "\n").utf8).write(to: transcript)
        monitor.poll()
        #expect(store.sessions[0].state == .working)

        let failed = #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"t","last_agent_message":null,"error":{"message":"You’ve hit your usage limit. Try again later.","codex_error_info":"usage_limit_exceeded"}}}"#
        try Data((finished + "\n" + failed + "\n").utf8).write(to: transcript)
        monitor.poll()
        #expect(store.sessions[0].state == .failed("Usage limit reached"))
    }

    @Test func readsPastLinesLongerThanTheReadLimit() throws {
        let transcript = FileManager.default.temporaryDirectory.appending(path: "TranscriptMonitorTests.\(UUID().uuidString).jsonl")
        try Data().write(to: transcript)
        defer { try? FileManager.default.removeItem(at: transcript) }
        var interrupted: [String] = []
        let monitor = TranscriptMonitor { interrupted.append($0) }
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "local", transcriptPath: transcript.path, prompt: "x"))
        monitor.track(store.sessions)

        let image = #"{"type":"user","message":{"content":""# + String(repeating: "A", count: Int(TranscriptReader.tailSize) + 200_000) + #""}}"#
        try Data((image + "\n" + Self.interrupted + "\n").utf8).write(to: transcript)
        for _ in 0..<5 { monitor.poll() }
        #expect(interrupted == ["local"])
    }

    @Test func reportsInterruptionsAppendedWhileASessionWorks() throws {
        let transcript = FileManager.default.temporaryDirectory.appending(path: "TranscriptMonitorTests.\(UUID().uuidString).jsonl")
        try Data((Self.interrupted + "\n").utf8).write(to: transcript)
        defer { try? FileManager.default.removeItem(at: transcript) }
        func append(_ text: String) throws {
            let handle = try FileHandle(forWritingTo: transcript)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
            try handle.close()
        }

        var interrupted: [String] = []
        let monitor = TranscriptMonitor { interrupted.append($0) }
        let store = AgentSessionStore()
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "local", transcriptPath: transcript.path, prompt: "x"))
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "remote", transcriptPath: transcript.path, prompt: "x", host: "elsewhere"))
        store.apply(HookEvent(kind: .stop, sessionID: "finished", transcriptPath: transcript.path))
        monitor.track(store.sessions)

        monitor.poll()
        #expect(interrupted.isEmpty)

        try append(Self.progress + "\n")
        monitor.poll()
        #expect(interrupted.isEmpty)

        try append(String(Self.interrupted.prefix(40)))
        monitor.poll()
        #expect(interrupted.isEmpty)

        try append(String(Self.interrupted.dropFirst(40)) + "\n")
        monitor.poll()
        #expect(interrupted == ["local"])

        monitor.poll()
        #expect(interrupted == ["local"])

        try Data((Self.progress + "\n").utf8).write(to: transcript)
        monitor.poll()
        try append(Self.interrupted + "\n")
        monitor.poll()
        #expect(interrupted == ["local", "local"])

        store.markInterrupted("local")
        monitor.track(store.sessions)
        try append(Self.interrupted + "\n")
        monitor.poll()
        #expect(interrupted == ["local", "local"])
    }

    nonisolated static let started = #"{"type":"call-started","sessionId":"s","toolUseId":"call_1","name":"Bash","input":{"command":"touch one"}}"#
    nonisolated static let denied = #"{"isSidechain":false,"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"No","is_error":true,"tool_use_id":"call_1"}]}}"#
    static let askingHook = #"{"isSidechain":false,"type":"attachment","attachment":{"type":"hook_success","hookName":"PreToolUse:Bash","toolUseID":"call_1","hookEvent":"PreToolUse"}}"#

    @Test(arguments: [nil, "a1"], [started, denied]) func promptsAnsweredOutsideIsletCloseOnceTheTranscriptShowsIt(agentID: String?, answer: String) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "TranscriptMonitorTests.\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let transcript = agentID == nil ? "s.jsonl" : "s/subagents/agent-a1.jsonl"
        let url = folder.appending(path: transcript)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((Self.progress + "\n").utf8).write(to: url)

        let store = AgentSessionStore()
        let monitor = TranscriptMonitor { store.markInterrupted($0) } onAnswer: { store.closeRequests(answeredIn: $0, calls: $1) }
        let input: JSONValue = .object(["command": .string("touch one")])
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", transcriptPath: folder.appending(path: "s.jsonl").path, prompt: "go"))
        store.apply(HookEvent(kind: .preToolUse, sessionID: "s", toolName: "Bash", toolInput: input, toolUseID: "call_1", agentID: agentID))
        store.apply(HookEvent(kind: .permissionRequest, sessionID: "s", toolName: "Bash", toolInput: input, agentID: agentID))
        monitor.track(store.sessions)

        try Data((Self.progress + "\n" + Self.askingHook + "\n").utf8).write(to: url)
        monitor.poll()
        #expect(store.sessions[0].state == .needsAttention("Wants to run touch one"))

        try Data((Self.progress + "\n" + Self.askingHook + "\n" + answer + "\n").utf8).write(to: url)
        monitor.poll()
        #expect(store.sessions[0].state == .working)
    }

    @Test func anInterruptionBeforeTheNextPromptDoesNotEndTheNewTurn() throws {
        let transcript = FileManager.default.temporaryDirectory.appending(path: "TranscriptMonitorTests.\(UUID().uuidString).jsonl")
        try Data((Self.progress + "\n").utf8).write(to: transcript)
        defer { try? FileManager.default.removeItem(at: transcript) }
        var clock = Date(timeIntervalSince1970: 1_000_000)
        var interrupted: [String] = []
        let monitor = TranscriptMonitor { interrupted.append($0) }
        let store = AgentSessionStore(now: { clock })
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", transcriptPath: transcript.path, prompt: "first"))
        monitor.track(store.sessions)

        let handle = try FileHandle(forWritingTo: transcript)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((Self.interrupted + "\n").utf8))
        try handle.close()
        clock += 1
        store.apply(HookEvent(kind: .userPromptSubmit, sessionID: "s", prompt: "second"))
        monitor.track(store.sessions)
        monitor.poll()

        #expect(interrupted.isEmpty)
        #expect(store.sessions[0].state == .working)
    }
}
