import Foundation

/// A T3 Code server on another machine, with the key that lets Islet read its threads.
struct T3Server: Sendable, Equatable {
    /// Prints the line that connects Islet. Its key can only read and is valid for a year.
    static let command = #"echo "$(t3 mcp url) $(hostname -s) $(t3 auth session issue --scope orchestration:read --ttl 365d --label Islet --token-only)""#

    let address: URL
    /// What hooks on the machine call it. T3 Code can have another name for it.
    let hostName: String
    let key: String

    init?(line: String) {
        let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count > 2, let url = URL(string: parts[0]), ["https", "http"].contains(url.scheme), let address = URL(string: "/", relativeTo: url) else { return nil }
        self.address = address.absoluteURL
        hostName = parts[1]
        // Terminals can break a long line in two.
        key = parts.dropFirst(2).joined()
    }

    var line: String { "\(address.absoluteString) \(hostName) \(key)" }
}

enum T3Update: Sendable {
    /// The name of the machine.
    case host(String)
    case list([T3Thread], projects: [T3Project])
    case thread(T3Thread)
    case removedThread(String)
    case project(T3Project)
}

typealias T3Updates = @Sendable (T3Server) -> AsyncThrowingStream<T3Update, any Error>

enum T3Error: Error, Equatable {
    case keyRejected
    case unsupportedVersion
    case failed(String)
}

/// The live connection that T3 Code's own apps use. The server pushes every change through it.
extension T3Server {
    private struct Description: Decodable {
        var label: String
    }

    private static let subscription = #"{"_tag":"Request","id":"1","tag":"orchestration.subscribeShell","payload":{"omitIdleSubagents":true,"omitOlderSettled":true},"headers":[]}"#
    private static let acknowledgement = #"{"_tag":"Ack","requestId":"1"}"#

    /// Starts with the whole list and only ends with an error.
    static func updates(from server: T3Server) -> AsyncThrowingStream<T3Update, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    continuation.yield(.host(try await server.name()))
                    try await server.follow { continuation.yield($0) }
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func name() async throws -> String {
        let request = URLRequest(url: address.appending(path: ".well-known/t3/environment"), timeoutInterval: 15)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Description.self, from: data).label
    }

    /// The server sends something at least every 20 seconds, so a longer silence means that the connection is dead.
    func follow(silenceLimit: TimeInterval = 45, _ onUpdate: @Sendable (T3Update) -> Void) async throws {
        var url = URLComponents(url: address.appending(path: "ws"), resolvingAgainstBaseURL: true)
        url?.scheme = address.scheme == "https" ? "wss" : "ws"
        url?.queryItems = [URLQueryItem(name: "orchestrationProtocol", value: "2")]
        guard let url = url?.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: silenceLimit)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let socket = URLSession.shared.webSocketTask(with: request)
        // The list can be larger than the 1 MB that are allowed by default.
        socket.maximumMessageSize = 32 << 20
        socket.resume()
        defer { socket.cancel(with: .goingAway, reason: nil) }
        try await withTaskCancellationHandler {
            do {
                try await socket.send(.string(Self.subscription))
                while true {
                    let watchdog = Task {
                        try await Task.sleep(for: .seconds(silenceLimit))
                        socket.cancel(with: .goingAway, reason: nil)
                    }
                    defer { watchdog.cancel() }
                    let message = try T3Message.decode(await socket.receive())
                    switch message.tag {
                    case "Chunk":
                        message.updates.forEach(onUpdate)
                        try await socket.send(.string(Self.acknowledgement))
                    case "Exit", "Defect": throw message.failure.map(T3Error.failed) ?? T3Error.unsupportedVersion
                    default: break
                    }
                }
            } catch {
                switch (socket.response as? HTTPURLResponse)?.statusCode {
                case 401, 403: throw T3Error.keyRejected
                case 426: throw T3Error.unsupportedVersion
                default: throw error
                }
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }
}

struct T3Message: Decodable {
    private struct Item: Decodable {
        struct Snapshot: Decodable {
            var threads: [T3Thread]
            var projects: [T3Project]
        }

        var kind: String
        var location: String?
        var snapshot: Snapshot?
        var resolvedRepositoryIdentityRoots: [String]?
        var thread: T3Thread?
        var threadId: String?
        var project: T3Project?

        var update: T3Update? {
            switch kind {
            // Snapshots with this field only add details about the projects and have no threads.
            case "snapshot" where resolvedRepositoryIdentityRoots == nil: snapshot.map { .list($0.threads, projects: $0.projects) }
            case "thread.updated" where location == "active": thread.map(T3Update.thread)
            case "thread.updated", "thread.removed": (threadId ?? thread?.id).map(T3Update.removedThread)
            case "project.updated": project.map(T3Update.project)
            default: nil
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case tag = "_tag"
        case values
        case exit
    }

    let tag: String
    let updates: [T3Update]
    /// Why the server ended the stream. `nil` if it didn't understand the request.
    let failure: String?

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tag = try container.decode(String.self, forKey: .tag)
        updates = try container.decodeIfPresent([Item].self, forKey: .values)?.compactMap(\.update) ?? []
        failure = try container.decodeIfPresent(JSONValue.self, forKey: .exit)?["cause"]?.arrayValue?.first?["error"]?["message"]?.stringValue
    }

    static func decode(_ message: URLSessionWebSocketTask.Message) throws -> T3Message {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            try Date(decoder.singleValueContainer().decode(String.self), strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        }
        switch message {
        case .string(let text): return try decoder.decode(T3Message.self, from: Data(text.utf8))
        case .data(let data): return try decoder.decode(T3Message.self, from: data)
        @unknown default: throw T3Error.unsupportedVersion
        }
    }
}
