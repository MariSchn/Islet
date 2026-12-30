import Foundation
import IsletCore
import Network
import Testing
@testable import AgentsPlugin

struct T3ServerTests {
    @Test func readsWhatTheCommandPrints() throws {
        let server = try #require(T3Server(line: "https://t3.example/mcp node1 abc.def\n"))
        #expect(server.address.absoluteString == "https://t3.example/")
        #expect(server.hostName == "node1")
        #expect(server.key == "abc.def")
        #expect(T3Server(line: server.line) == server)
        #expect(T3Server(line: "https://t3.example/mcp node1 abc\n.def") == server)
        for line in ["", " node1 abc.def", "https://t3.example/mcp node1 ", "zsh: command not found: t3"] {
            #expect(T3Server(line: line) == nil)
        }
    }

    @Test func readsTheListAndItsChanges() throws {
        func updates(_ item: String) throws -> [T3Update] {
            try T3Message.decode(.string(#"{"_tag":"Chunk","requestId":"1","values":[\#(item)]}"#)).updates
        }
        let thread = try T3Thread.json()
        let projects = #"[{"id":"p1","title":"Islet","workspaceRoot":"/home/me/Islet"}]"#
        guard case .list(let threads, let listed) = try updates(#"{"kind":"snapshot","snapshot":{"threads":[\#(thread)],"archivedThreads":[],"projects":\#(projects)}}"#).first else { throw T3Error.unsupportedVersion }
        #expect(threads.map(\.id) == ["t1"])
        #expect(listed.map(\.workspaceRoot) == ["/home/me/Islet"])
        // Only adds details about the projects.
        #expect(try updates(#"{"kind":"snapshot","resolvedRepositoryIdentityRoots":["/home/me/Islet"],"snapshot":{"threads":[],"archivedThreads":[],"projects":\#(projects)}}"#).isEmpty)
        for item in [#"{"kind":"thread.updated","location":"archive","thread":\#(thread)}"#, #"{"kind":"thread.removed","location":"active","threadId":"t1"}"#] {
            guard case .removedThread("t1") = try updates(item).first else { throw T3Error.unsupportedVersion }
        }
        #expect(try updates(#"{"kind":"cursor","sequence":9}"#).isEmpty)
        #expect(try T3Message.decode(.string(#"{"_tag":"Pong"}"#)).updates.isEmpty)
        #expect(throws: DecodingError.self) { try updates(#"{"kind":"thread.updated","location":"active","thread":{"id":"t1"}}"#) }
    }

    @Test(arguments: [(401, T3Error.keyRejected), (426, .unsupportedVersion)])
    func tellsWhyAServerRefuses(status: Int, reason: T3Error) async throws {
        let port = HookServerTests().freePort()
        let http = LocalHTTPServer(port: port)
        try await http.start { request in
            if request.path == "/.well-known/t3/environment" { return .json(200, #"{"label":"node1"}"#) }
            let isExpected = request.path == "/ws?orchestrationProtocol=2" && request.bearerToken == "key"
            return .json(isExpected ? status : 404)
        }
        let server = try #require(T3Server(line: "http://127.0.0.1:\(port)/mcp node1 key"))
        var hosts: [String] = []
        await #expect(throws: reason) {
            for try await update in T3Server.updates(from: server) {
                if case .host(let host) = update { hosts.append(host) }
            }
        }
        #expect(hosts == ["node1"])
        await http.stop()
    }

    @Test(.timeLimit(.minutes(1))) func aStoppedConnectionEndsItsRequest() async throws {
        let port = HookServerTests().freePort()
        let http = LocalHTTPServer(port: port)
        let (events, continuation) = AsyncStream.makeStream(of: String.self)
        try await http.start { _ in
            continuation.yield("requested")
            try? await Task.sleep(for: .seconds(5))
            continuation.yield(Task.isCancelled ? "cancelled" : "answered")
            return .json(200)
        }
        let server = try #require(T3Server(line: "http://127.0.0.1:\(port)/mcp node1 key"))
        let task = Task { for try await _ in T3Server.updates(from: server) {} }
        var iterator = events.makeAsyncIterator()
        #expect(await iterator.next() == "requested")
        task.cancel()
        #expect(await iterator.next() == "cancelled")
        await http.stop()
    }

    /// Answers the subscription with one message and then stays silent.
    private func serve(_ answer: String, onEvent: @escaping @Sendable (String) -> Void = { _ in }) throws -> (server: T3Server, listener: NWListener) {
        let port = HookServerTests().freePort()
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        let listener = try NWListener(using: parameters, on: #require(NWEndpoint.Port(rawValue: port)))
        listener.newConnectionHandler = { connection in
            @Sendable func receive() {
                connection.receiveMessage { data, _, _, _ in
                    guard let data else { return onEvent("closed") }
                    let message = String(decoding: data, as: UTF8.self)
                    if message.contains("subscribeShell") {
                        onEvent("subscribed")
                        connection.send(content: Data(answer.utf8), contentContext: .init(identifier: "answer", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)]), completion: .idempotent)
                    } else {
                        onEvent(message)
                    }
                    receive()
                }
            }
            receive()
            connection.start(queue: .global())
        }
        listener.start(queue: .global())
        return (try #require(T3Server(line: "http://127.0.0.1:\(port)/mcp node1 key")), listener)
    }

    private let removal = #"{"_tag":"Chunk","requestId":"1","values":[{"kind":"thread.removed","location":"active","threadId":"t1"}]}"#

    @Test(.timeLimit(.minutes(1))) func confirmsEveryMessageAndEndsASilentConnection() async throws {
        let (events, continuation) = AsyncStream.makeStream(of: String.self)
        let (server, listener) = try serve(removal) { continuation.yield($0) }
        defer { listener.cancel() }
        await #expect(throws: (any Error).self) {
            try await server.follow(silenceLimit: 2) { update in
                guard case .removedThread("t1") = update else { return }
                continuation.yield("updated")
            }
        }
        var iterator = events.makeAsyncIterator()
        for event in ["subscribed", "updated", #"{"_tag":"Ack","requestId":"1"}"#, "closed"] {
            #expect(await iterator.next() == event)
        }
    }

    @Test(.timeLimit(.minutes(1))) func aCancelledConnectionIsClosed() async throws {
        let (events, continuation) = AsyncStream.makeStream(of: String.self)
        let (server, listener) = try serve(removal) { continuation.yield($0) }
        defer { listener.cancel() }
        let task = Task { try await server.follow(silenceLimit: 3600) { _ in } }
        var iterator = events.makeAsyncIterator()
        for event in ["subscribed", #"{"_tag":"Ack","requestId":"1"}"#] {
            #expect(await iterator.next() == event)
        }
        task.cancel()
        #expect(await iterator.next() == "closed")
    }

    @Test(.timeLimit(.minutes(1)), arguments: [
        (#"{"_tag":"Fail","error":{"_tag":"SnapshotError","message":"Try again"}}"#, T3Error.failed("Try again")),
        (#"{"_tag":"Die","defect":"Unknown request tag: orchestration.subscribeShell"}"#, .unsupportedVersion),
    ])
    func tellsWhyTheServerEndsTheStream(cause: String, reason: T3Error) async throws {
        let (server, listener) = try serve(#"{"_tag":"Exit","requestId":"1","exit":{"_tag":"Failure","cause":[\#(cause)]}}"#)
        defer { listener.cancel() }
        await #expect(throws: reason) { try await server.follow { _ in } }
    }
}
