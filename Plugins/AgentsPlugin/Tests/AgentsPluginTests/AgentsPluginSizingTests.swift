import Foundation
import IsletCore
import IsletTestSupport
import Testing
@testable import AgentsPlugin

@MainActor
struct AgentsPluginSizingTests {
    private let controller = AgentsController(token: "t", home: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), port: 0, alerts: .silent)

    private var listHeight: CGFloat { AgentsPlugin.contentSize(for: controller).height - 2 * AgentsPlugin.contentPadding }

    private func start(_ ids: String...) {
        for id in ids {
            controller.store.apply(HookEvent(kind: .userPromptSubmit, sessionID: id, cwd: "/tmp/\(id)", prompt: "Refactor the parser"))
        }
    }

    private func finish(_ id: String, answer: String? = nil) {
        controller.store.apply(HookEvent(kind: .stop, sessionID: id, lastAssistantMessage: answer))
    }

    @Test func theListGrowsWithTheSessionsUntilItScrolls() {
        #expect(AgentsPlugin.contentSize(for: controller) == CGSize(width: 520, height: 130))
        start("a")
        #expect(AgentsPlugin.contentSize(for: controller) == CGSize(width: 520, height: 74))
        start("b")
        #expect(listHeight == 100)
        for index in 0..<10 { start("\(index)") }
        #expect(listHeight == AgentsPlugin.maxListHeight)
    }

    @Test func readResultsTakeLessRoomThanNewOnes() {
        start("a", "b")
        finish("a")
        #expect(listHeight == 100)
        finish("a", answer: "The parser is a third of its size now.")
        let withAnswer = listHeight
        #expect(withAnswer > 100)
        controller.store.markRead("a")
        #expect(listHeight == 88)
    }

    nonisolated private static let states: [[HookEvent]] = [
        [HookEvent(kind: .preToolUse, sessionID: "a", toolName: "Read"), HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Read")],
        [HookEvent(kind: .stop, sessionID: "a")],
        [HookEvent(kind: .stop, sessionID: "a", lastAssistantMessage: "# Done\n\nIt works.\n\n- One\n- Two")],
        [HookEvent(kind: .notification, sessionID: "a", notificationType: "elicitation_dialog")],
        ask("Bash", ["command": .string("make")]),
        ask("Bash", ["command": .string("make build\nmake test\nmake install\nmake clean\nmake all\nmake dist")]),
        ask("ExitPlanMode", ["plan": .string("# Plan\n\n1. Read it\n2. Rewrite it")]),
        ask("AskUserQuestion", ["questions": .array([.object(["question": .string("Which one?"), "header": .string("Parser"), "options": .array([.object(["label": .string("A"), "description": .string("The old one")]), .object(["label": .string("B")])])])])]),
        ask("AskUserQuestion", ["questions": .array([.object(["question": .string("Which ones?"), "multiSelect": .bool(true), "options": .array([.object(["label": .string("A")])])])])]),
    ]

    nonisolated private static func ask(_ tool: String, _ input: [String: JSONValue]) -> [HookEvent] {
        [.preToolUse, .permissionRequest].map { HookEvent(kind: $0, sessionID: "a", toolName: tool, toolInput: .object(input)) }
    }

    @Test(arguments: states) func theScreenFillsTheSize(events: [HookEvent]) {
        start("a", "b")
        events.forEach { controller.store.apply($0) }
        #expect(abs(unusedHeight(of: AgentsPlugin.contentSize(for: controller), showing: AgentsScreen(controller: controller))) <= 1)
        let closed = listHeight
        controller.toggleOpened("a")
        #expect(listHeight > closed)
        #expect(abs(unusedHeight(of: AgentsPlugin.contentSize(for: controller), showing: AgentsScreen(controller: controller))) <= 1)
    }

    /// Cards of their own have gaps around them, so the height depends on the order.
    @Test func theSizeFitsTheOrderThatThePointerHolds() {
        start("a", "b", "c")
        controller.frozenOrder = controller.store.orderedSessions.map(\.id)
        controller.store.apply(HookEvent(kind: .notification, sessionID: "b", notificationType: "elicitation_dialog"))
        let frozen = listHeight
        #expect(abs(unusedHeight(of: AgentsPlugin.contentSize(for: controller), showing: AgentsScreen(controller: controller))) <= 1)
        controller.frozenOrder = nil
        #expect(listHeight == frozen - SessionCard.Metrics.gap)
    }

    @Test func longAnswersScroll() {
        func height(paragraphs: Int) -> CGFloat {
            start("a")
            finish("a", answer: Array(repeating: "Done.", count: paragraphs).joined(separator: "\n\n"))
            return listHeight
        }
        controller.toggleOpened("a")
        start("a")
        controller.toggleOpened("a")
        #expect(height(paragraphs: 2) > height(paragraphs: 1))
        #expect(height(paragraphs: 15) == height(paragraphs: 200))
    }

    @Test func openedSessionsShowAtMostTheConfiguredNumberOfSteps() {
        start("a")
        for index in 0..<10 {
            let input: JSONValue = .object(["pattern": .string("\(index)")])
            controller.store.apply(HookEvent(kind: .postToolUse, sessionID: "a", toolName: "Grep", toolInput: input))
        }
        controller.display.historyLength = 3
        let closed = listHeight
        controller.toggleOpened("a")
        let three = listHeight
        controller.display.historyLength = 5
        #expect(listHeight == three + 2 * 22)
        controller.toggleOpened("a")
        #expect(listHeight == closed)
    }

    /// A measured view doesn't pass on what it reads.
    @Test func theSizeFollowsWhatTheCardsShow() async {
        start("a")
        for change in [{ $0.toggleOpened("a") }, { $0.display.historyLength = 3 }, { $0.begunAnswers = [UUID(): QuestionAnswers(questions: [])] }] as [(AgentsController) -> Void] {
            await confirmation { changed in
                withObservationTracking {
                    _ = AgentsPlugin.contentSize(for: controller)
                } onChange: {
                    changed()
                }
                change(controller)
            }
        }
    }

    @Test func historyLengthStaysWithinItsRange() {
        var display = DisplaySettings()
        #expect(display.historyLength == 8)
        display.historyLength = 0
        #expect(display.historyLength == DisplaySettings.historyLengthRange.lowerBound)
        display.historyLength = 500
        #expect(display.historyLength == ActivityEntry.limit)
    }
}
