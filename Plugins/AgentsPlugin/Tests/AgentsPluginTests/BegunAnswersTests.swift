import AppKit
import IsletCore
import SwiftUI
import Testing
@testable import AgentsPlugin

@MainActor
struct BegunAnswersTests {
    @Test func aTypedAnswerSurvivesClosingTheNotch() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "BegunAnswersTests." + UUID().uuidString)
        let controller = AgentsController(token: "t", home: home, port: 0, alerts: .silent)
        controller.store.apply(HookEvent(kind: .permissionRequest, sessionID: "a", toolName: "AskUserQuestion", toolInput: .object([
            "questions": .array([.object(["question": .string("Which one?"), "options": .array([.object(["label": .string("A")])])])]),
        ])))
        let request = try #require(controller.store.sessions[0].pendingRequest)
        guard case .question(let questions) = request.kind else { throw CancellationError() }
        var answers = QuestionAnswers(questions: questions)
        answers.typed = ""
        controller.begunAnswers[request.id] = answers

        try await showScreen(of: controller) { field in
            field.insertText("Neither", replacementRange: NSRange(location: 0, length: 0))
            try await waitUntil { controller.begunAnswers[request.id]?.typed == "Neither" }
        }
        try await showScreen(of: controller) { field in
            #expect(field.string == "Neither")
        }

        controller.sessionsDidChange()
        #expect(controller.begunAnswers.count == 1)
        controller.decide(request.id, .answers(["Which one?": "Neither"]))
        controller.sessionsDidChange()
        #expect(controller.begunAnswers.isEmpty)
    }

    @Test(arguments: [(HookEvent.Kind.permissionRequest, "AskUserQuestion", AgentSession.State.working), (.preToolUse, "request_user_input", .needsAttention("Has a question"))])
    func aClickOnlyAnswersQuestionsThatWaitForIslet(kind: HookEvent.Kind, tool: String, state: AgentSession.State) {
        let controller = AgentsController(token: "t", home: URL(filePath: "/nonexistent"), port: 0, alerts: .silent)
        controller.store.apply(HookEvent(kind: kind, sessionID: "a", toolName: tool, toolInput: .object([
            "questions": .array([.object(["question": .string("Which one?"), "options": .array([.object(["label": .string("A")])])])]),
        ]), agent: tool == "AskUserQuestion" ? .claudeCode : .codex))
        let window = window(showing: RequestView(session: controller.store.sessions[0], controller: controller).frame(maxHeight: .infinity, alignment: .top))
        defer { window.orderOut(nil) }
        // The first option is below the question.
        let option = CGPoint(x: 100, y: window.frame.height - 45)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: option, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        #expect(controller.store.sessions[0].state == state)
    }

    private func showScreen(of controller: AgentsController, whileTyping: (NSTextView) async throws -> Void) async throws {
        let window = window(showing: AgentsScreen(controller: controller))
        defer { window.orderOut(nil) }
        try await waitUntil { window.firstResponder is NSTextView }
        try await whileTyping(try #require(window.firstResponder as? NSTextView))
    }

    private func window(showing view: some View) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 520, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        return window
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
