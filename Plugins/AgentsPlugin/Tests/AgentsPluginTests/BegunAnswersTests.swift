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

    private func showScreen(of controller: AgentsController, whileTyping: (NSTextView) async throws -> Void) async throws {
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 520, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: AgentsScreen(controller: controller))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await waitUntil { window.firstResponder is NSTextView }
        try await whileTyping(try #require(window.firstResponder as? NSTextView))
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
