import Foundation
import IsletCore
import IsletTestSupport
import Testing
@testable import AgentsPlugin

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct T3ConnectionTests {
    /// Stands in for a server and the network of the Mac.
    @MainActor
    private final class Fixture {
        typealias Attempt = AsyncThrowingStream<T3Update, any Error>.Continuation

        var time = Date(timeIntervalSince1970: 1_798_631_000)
        var alerts: [String] = []
        private(set) var store: AgentSessionStore!
        private(set) var connection: T3Connection!
        private var connects = 0
        private let attempts: AsyncStream<Attempt>
        private let network: AsyncStream<Bool>.Continuation

        init() throws {
            let (attempts, attempt) = AsyncStream.makeStream(of: Attempt.self)
            let (networkUpdates, network) = AsyncStream.makeStream(of: Bool.self)
            self.attempts = attempts
            self.network = network
            store = AgentSessionStore(now: { [weak self] in self?.time ?? .now })
            store.onAlert = { [weak self] alert in
                switch alert {
                case .needsAttention(let session): self?.alerts.append("\(session.id) needs you")
                case .finished(let session): self?.alerts.append("\(session.id) finished")
                }
            }
            connection = T3Connection(server: try #require(T3Server(line: "https://t3.example/mcp node1 key")), store: store, updates: { _ in AsyncThrowingStream { attempt.yield($0) } }, networkUpdates: { networkUpdates })
            connection.start()
        }

        func nextAttempt() async throws -> Attempt {
            var iterator = attempts.makeAsyncIterator()
            return try #require(await iterator.next())
        }

        /// Returns the first attempt to connect, and after that the one that follows a change of the network.
        func connect(_ threads: [T3Thread]? = nil) async throws -> Attempt {
            // The network reports its current state before the first change.
            network.yield(true)
            let attempt = try await nextAttempt()
            if let threads {
                connects += 1
                attempt.yield(.host("Big Box"))
                attempt.yield(.list(threads, projects: [T3Project(id: "p1", workspaceRoot: "/home/me/Islet")]))
                attempt.yield(.host("Big Box \(connects)"))
                try await waitUntil { connection.host == "Big Box \(connects)" }
            }
            return attempt
        }

        var states: [String: AgentSession.State] {
            Dictionary(uniqueKeysWithValues: store.sessions.map { ($0.id, $0.state) })
        }
    }

    private func thread(_ id: String, _ changes: [String: Any] = [:]) throws -> T3Thread {
        try .make(changes.merging(["id": id]) { $1 })
    }

    private func finished(_ id: String, _ changes: [String: Any] = [:]) throws -> T3Thread {
        try thread(id, T3Thread.completed.merging(changes) { $1 })
    }

    private let asking: [String: Any] = ["pendingRuntimeRequest": ["kind": "command"]]
    private let waiting: [String: Any] = ["pendingBackgroundTasks": [["taskId": "s", "kind": "subagent"]]]
    private let nextTurn: [String: Any] = ["activeRunId": "r2", "latestRunId": "r2"]
    private let message: [String: Any] = ["latestUserAuthoredMessageAt": "2026-12-30T11:41:40.349Z"]

    @Test func sessionsFollowTheServer() async throws {
        let fixture = try Fixture()
        let server = try await fixture.connect([thread("a"), thread("b", asking)])
        #expect(fixture.connection.status == .connected)
        #expect(fixture.states == ["a": .working, "b": .needsAttention("Needs permission")])
        #expect(fixture.store.sessions.allSatisfy { $0.projectName == "Islet" })
        #expect(fixture.alerts == ["b needs you"])

        server.yield(.thread(try thread("b")))
        server.yield(.thread(try finished("a")))
        try await waitUntil { fixture.states == ["a": .done, "b": .working] }
        fixture.store.markRead("a")
        server.yield(.thread(try finished("a", ["title": "Renamed"])))
        server.yield(.removedThread("b"))
        try await waitUntil { fixture.store.sessions.map(\.title) == ["Renamed"] }
        #expect(fixture.store.sessions[0].isRead)
        #expect(fixture.alerts == ["b needs you", "a finished"])

        server.yield(.thread(try finished("a", ["settledOverride": "settled"])))
        try await waitUntil { fixture.store.sessions.isEmpty }
    }

    @Test func turnsThatEndedUnnoticedAreListedWithoutAnAlert() async throws {
        let fixture = try Fixture()
        var announcer = StatusAnnouncer()
        fixture.store.isScreenVisible = true
        _ = try await fixture.connect([
            finished("a"), finished("old", ["latestRunCompletedAt": "2026-12-29T23:43:00.000Z"]),
            finished("stopped", ["status": "cancelled"]), thread("unused", ["status": "idle", "activityRunStatus": NSNull()]),
        ])
        #expect(fixture.states == ["a": .done])
        #expect(announcer.announcement(for: fixture.store.sessions) == nil)
        #expect(fixture.store.sessions.allSatisfy { $0.isSeen && $0.hasNewResult })
        fixture.store.isScreenVisible = false
        fixture.store.markRead("a")

        // The Mac was asleep meanwhile.
        fixture.time += 3600
        let unnoticed = ["latestRunId": "r2", "latestRunStartedAt": "2026-12-30T12:00:00.000Z", "latestRunCompletedAt": "2026-12-30T12:10:00.000Z"]
        let server = try await fixture.connect([finished("a", unnoticed), finished("b", unnoticed), finished("c", unnoticed.merging(["status": "failed"]) { $1 }), thread("d")])
        #expect(fixture.states == ["a": .done, "b": .done, "c": .failed("The request failed"), "d": .working])
        #expect(!fixture.store.sessions.contains { $0.isSeen || $0.isRead })
        #expect(announcer.announcement(for: fixture.store.sessions) == nil)
        #expect(fixture.alerts.isEmpty)

        server.yield(.thread(try finished("d")))
        try await waitUntil { fixture.states["d"] == .done }
        #expect(announcer.announcement(for: fixture.store.sessions)?.text == "Fix the build finished")
        #expect(fixture.alerts == ["d finished"])
    }

    @Test func aDroppedConnectionOnlyShowsOnceConnectingAgainFails() async throws {
        let fixture = try Fixture()
        fixture.store.isScreenVisible = true
        let first = try await fixture.connect([thread("a"), thread("b"), thread("c"), thread("d"), finished("e", waiting)])
        first.yield(.thread(try finished("d")))
        first.finish(throwing: URLError(.networkConnectionLost))
        try await waitUntil { fixture.connection.status == .connecting }
        #expect(!fixture.store.sessions.contains { $0.isUnreachable })
        #expect(fixture.store.workingSessions.map(\.id).sorted() == ["a", "b", "c", "e"])
        fixture.store.isScreenVisible = false

        try await fixture.connect().finish(throwing: URLError(.cannotConnectToHost))
        try await waitUntil { fixture.connection.status.error != nil }
        #expect(fixture.connection.status.refusal == nil)
        #expect(Set(fixture.store.sessions.filter(\.isUnreachable).map(\.id)) == ["a", "b", "c", "e"])
        #expect(fixture.store.workingSessions.isEmpty)

        fixture.alerts = []
        _ = try await fixture.connect([thread("a"), finished("b"), finished("d")])
        #expect(fixture.states == ["a": .working, "b": .done, "d": .done])
        #expect(!fixture.store.sessions.contains { $0.isUnreachable })
        #expect(fixture.store.sessions.first { $0.id == "d" }?.isSeen == true)
        #expect(fixture.alerts == ["b finished"])
    }

    @Test func aFailedConnectionIsTriedAgainByItself() async throws {
        let fixture = try Fixture()
        try await fixture.connect().finish(throwing: T3Error.failed("Try again"))
        try await waitUntil { fixture.connection.status == .unreachable("Try again") }
        try await fixture.nextAttempt().yield(.list([thread("a")], projects: []))
        try await waitUntil { fixture.states == ["a": .working] }
    }

    @Test(arguments: [T3Error.keyRejected, .unsupportedVersion]) func aRefusalAsksForTheUser(error: T3Error) async throws {
        let fixture = try Fixture()
        let attempt = try await fixture.connect()
        attempt.yield(.host("Big Box"))
        attempt.finish(throwing: error)
        try await waitUntil { fixture.connection.status.refusal?.contains("Big Box") == true }
    }

    @Test func onlyTheLatestConnectionStaysOpen() async throws {
        func isOpen(_ attempt: Fixture.Attempt) -> Bool {
            if case .terminated = attempt.yield(.host("Big Box")) { false } else { true }
        }
        let fixture = try Fixture()
        let first = try await fixture.connect([thread("a")])
        let second = try await fixture.connect([thread("a")])
        #expect(!isOpen(first))
        #expect(isOpen(second))

        second.yield(.thread(try thread("b")))
        fixture.store.dismiss("a")
        fixture.connection.stop()
        fixture.store.removeT3Sessions(of: fixture.connection.id)
        for _ in 0..<100 { await Task.yield() }
        #expect(!isOpen(second))
        #expect(fixture.store.sessions.isEmpty)
        #expect(fixture.store.snapshot().dismissed == [:])
    }

    @Test func hooksDontReportTheSameSessionsAgain() async throws {
        let fixture = try Fixture()
        func prompt(_ id: String, host: String, terminal: String? = "com.t3tools.t3code") {
            fixture.store.apply(HookEvent(kind: .userPromptSubmit, sessionID: id, prompt: "go", agent: .codex, host: host, terminal: terminal.flatMap(TerminalApp.init)))
        }
        prompt("earlier", host: "NODE1")
        let server = try await fixture.connect([thread("a")])
        #expect(fixture.states.keys.sorted() == ["a"])
        prompt("same", host: "node1")
        prompt("same, by the name in T3 Code", host: "Big Box")
        prompt("ssh", host: "node1", terminal: nil)
        prompt("elsewhere", host: "node2")
        // Before its update, the hook script there didn't recognize T3 Code.
        prompt("updated", host: "node1", terminal: nil)
        prompt("updated", host: "node1")
        #expect(fixture.states.keys.sorted() == ["a", "elsewhere", "ssh"])

        // Without the server, hooks are the only source.
        server.finish(throwing: URLError(.networkConnectionLost))
        try await waitUntil { fixture.connection.status == .connecting }
        try await fixture.connect().finish(throwing: URLError(.cannotConnectToHost))
        try await waitUntil { fixture.connection.status.error != nil }
        prompt("fallback", host: "node1")
        #expect(fixture.states["fallback"] == .working)
    }

    @Test func dismissedSessionsComeBackWithTheUsersNextMessage() async throws {
        let fixture = try Fixture()
        // While T3 Code prepares a turn, it has another start time.
        let preparing: [String: Any] = ["activityRunStatus": "preparing", "activityRunStartedAt": "2026-12-30T11:41:40.349Z"]
        _ = try await fixture.connect([thread("a", asking), thread("b", preparing), thread("c")])
        for id in ["a", "b", "c"] { fixture.store.dismiss(id) }
        fixture.time += AgentSessionStore.remoteAttentionExpiry
        fixture.store.removeExitedSessions { _ in true }
        let server = try await fixture.connect([thread("a", asking), finished("b", ["latestRunCompletedAt": "2027-01-02T11:43:00.000Z"])])
        #expect(fixture.store.sessions.isEmpty)
        #expect(fixture.store.snapshot().dismissed?.keys.sorted() == ["a", "b"])
        // Background tasks start turns, too.
        server.yield(.thread(try thread("a", nextTurn)))
        server.yield(.thread(try thread("b", nextTurn.merging(message) { $1 })))
        try await waitUntil { !fixture.store.sessions.isEmpty }
        #expect(fixture.states == ["b": .working])
    }

    @Test func sessionsStayAsLongAsTheServerListsThem() async throws {
        let fixture = try Fixture()
        _ = try await fixture.connect([thread("a"), thread("b", asking), thread("c"), thread("d")])
        let server = try await fixture.connect([thread("a", message), thread("b", asking), finished("c"), thread("d", ["status": "queued", "activityRunStatus": NSNull()])])
        fixture.time += AgentSessionStore.remoteAttentionExpiry
        fixture.store.markUnreachableSessions()
        fixture.store.removeExitedSessions { _ in true }
        #expect(fixture.states == ["a": .working, "b": .needsAttention("Needs permission")])
        #expect(!fixture.store.sessions.contains { $0.isUnreachable })

        // After a restart, only the server knows how they are.
        let snapshot = try JSONDecoder().decode(SessionSnapshot.self, from: JSONEncoder().encode(fixture.store.snapshot()))
        #expect(snapshot.sessions == fixture.store.sessions)
        let restored = AgentSessionStore(now: { fixture.time })
        restored.onAlert = { _ in fixture.alerts.append("again") }
        restored.restore(snapshot) { _ in false }
        #expect(restored.sessions.map(\.state) == fixture.store.sessions.map(\.state))
        #expect(restored.sessions.allSatisfy { $0.isUnreachable })
        restored.replaceT3Sessions(of: fixture.connection.id, on: [], with: fixture.store.sessions)
        #expect(!restored.sessions.contains { $0.isUnreachable })
        #expect(fixture.alerts == ["b needs you", "c finished"])
        server.finish()
    }
}
