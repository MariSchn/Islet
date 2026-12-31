import Foundation
import Testing
@testable import AgentsPlugin

@MainActor
struct SessionStatusTests {
    private func session(_ id: String = "a", _ turn: AgentSession.Turn = .working, change: (inout AgentSession) -> Void = { _ in }) -> AgentSession {
        var session = AgentSession(id: id, agent: .claudeCode, turn: turn, startedAt: .now, turnStartedAt: .now, updatedAt: .now)
        change(&session)
        return session
    }

    @Test func theStatusTellsWhatASessionMeansToTheUser() {
        #expect(session().status == .working)
        #expect(session(change: { $0.isUnreachable = true }).status == .unreachable)
        #expect(session(change: { ($0.isUnreachable, $0.notice) = (true, "Has a question") }).status == .asking)
        #expect(session("a", .failed("Overloaded")).status == .failed)
        #expect(session("a", .ended).status == .newResult)
        #expect(session("a", .ended, change: { $0.isRead = true }).status == .read)
        #expect(session("a", .ended, change: { $0.isUnreachable = true }).status == .newResult)
    }

    @Test func theSecondLineSaysWhatTheRingDoesNot() {
        #expect(session().line == nil)
        #expect(session(change: { ($0.isRemote, $0.host) = (true, "node1") }).line?.text == "On node1")
        #expect(session(change: { ($0.isRemote, $0.host, $0.task) = (true, "node1", "Fix CI") }).line?.text == "Fix CI")
        #expect(session(change: { ($0.task, $0.activity) = ("Fix CI", "Read ci.yml") }).line?.text == "Read ci.yml")
        #expect(session("a", .ended, change: { $0.updatedAt += 52 }).line?.text == "Finished after 52s")
        #expect(session("a", .ended, change: { $0.updatedAt += 3_720 }).line?.text == "Finished after 1h 2m")
        #expect(session("a", .ended, change: { $0.isRead = true }).line == nil)
    }

    @Test func theCardKnowsWhatIsKnownOfARequest() {
        let command = ToolCall(name: "Bash", input: .object(["command": .string("make")]))
        let answerable = session { $0.pendingRequests = [PendingRequest(command)!] }
        #expect(!answerable.isAskingInApp && !answerable.asksWithoutDetails)
        #expect(answerable.line?.text == "Wants to run a command")

        let inApp = session { $0.requestsInTerminal = [TerminalRequest(call: command)] }
        #expect(inApp.isAskingInApp && !inApp.asksWithoutDetails)
        #expect(inApp.detailInApp == "make")

        // Inputs are not saved.
        let restored = session { $0.requestsInTerminal = [TerminalRequest(call: ToolCall(name: "Bash"))] }
        #expect(restored.isAskingInApp && restored.asksWithoutDetails)
        #expect(session { $0.notice = "Has a question" }.asksWithoutDetails)

        let plan = session { ($0.requestsInTerminal, $0.plan) = ([TerminalRequest(call: ToolCall(name: "ExitPlanMode"))], "# Plan") }
        #expect(plan.openPlan == "# Plan" && !plan.asksWithoutDetails)
        #expect(session { $0.plan = "# Plan" }.openPlan == nil)
    }

    @Test func rowsShareACardUnlessTheyAreOpenOrAskForSomething() {
        let asking = session("asking") { $0.notice = "Has a question" }
        let sessions = [asking, session("a"), session("b"), session("c"), session("d")]
        let edges = SessionCard.edges(of: sessions, opened: "c")
        #expect(edges.map(\.isFirst) == [true, false, false, false, false])
        #expect(edges.map(\.startsCard) == [true, true, false, true, true])
        #expect(edges.map(\.endsCard) == [true, false, true, true, true])
    }

    @Test func detailsSumUpTheSession() {
        let details = SessionDetails(costUSD: 1.23, linesAdded: 120, linesRemoved: 45, duration: .seconds(42 * 60))
        #expect(details.sessionSummary == "$1.23 · +120 −45 · 42 min")
    }
}
