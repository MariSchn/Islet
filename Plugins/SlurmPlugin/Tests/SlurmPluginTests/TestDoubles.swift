import Foundation
import IsletCore
import Synchronization
@testable import SlurmPlugin

/// A cluster that runs the `fake-slurm` script. Instead of connecting with ssh, it runs the command in a local login shell.
final class FakeCluster: CommandRunning {
    let folder: URL
    private let shell: String

    init(jobs: [String], time: Int, shell: String = "/bin/sh") throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "SlurmPluginTests." + UUID().uuidString)
        self.shell = shell
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = Bundle.module.url(forResource: "fake-slurm", withExtension: nil)!
        for tool in ["squeue", "sacct", "date"] {
            try FileManager.default.copyItem(at: script, to: folder.appending(path: tool))
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appending(path: tool).path)
        }
        try write(jobs.joined(separator: "\n") + "\n", to: "jobs")
        try setTime(time)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    func setTime(_ time: Int) throws {
        try write("\(time)", to: "now")
    }

    func write(_ text: String, to file: String) throws {
        try text.write(to: folder.appending(path: file), atomically: true, encoding: .utf8)
    }

    func run(_ executable: URL, arguments: [String], timeout: Duration) async throws -> CommandResult {
        guard !arguments.contains("-O") else { return CommandResult(status: 0, output: Data(), errorOutput: Data()) }
        return try await ProcessRunner(environment: ["PATH": "\(folder.path):/usr/bin:/bin"])
            .run(URL(filePath: shell), arguments: ["-c", arguments.last!], timeout: timeout)
    }
}

final class StubRunner: CommandRunning {
    private let calls = Mutex<[[String]]>([])
    private let respond: @Sendable ([String]) throws -> CommandResult

    init(respond: @escaping @Sendable ([String]) throws -> CommandResult) {
        self.respond = respond
    }

    var recordedCalls: [[String]] {
        calls.withLock { $0 }
    }

    func run(_ executable: URL, arguments: [String], timeout: Duration) async throws -> CommandResult {
        calls.withLock { $0.append(arguments) }
        return try respond(arguments)
    }
}

final class StubSlurmClient: SlurmClient {
    private struct State {
        var queue: Result<SlurmReply, SlurmError>
        var history: Result<SlurmReply, SlurmError>
        var queries: [SlurmQuery] = []
        var disconnected: [String] = []
    }

    private let state: Mutex<State>

    init(queue: Result<SlurmReply, SlurmError> = .success(reply()), history: Result<SlurmReply, SlurmError> = .success(reply())) {
        state = Mutex(State(queue: queue, history: history))
    }

    var queries: [SlurmQuery] { state.withLock { $0.queries } }
    var disconnected: [String] { state.withLock { $0.disconnected } }

    func setQueue(_ queue: Result<SlurmReply, SlurmError>) {
        state.withLock { $0.queue = queue }
    }

    func setHistory(_ history: Result<SlurmReply, SlurmError>) {
        state.withLock { $0.history = history }
    }

    func ask(_ query: SlurmQuery, on host: String) async throws -> SlurmReply {
        try state.withLock { state in
            state.queries.append(query)
            return try (query == .queue ? state.queue : state.history).get()
        }
    }

    func disconnect(from host: String) async {
        state.withLock { $0.disconnected.append(host) }
    }
}

let start = 1_800_000_000

func date(_ seconds: Int) -> Date {
    Date(timeIntervalSince1970: TimeInterval(start + seconds))
}

func reply(at seconds: Int = 0, _ jobs: [SlurmJob] = []) -> SlurmReply {
    SlurmReply(date: date(seconds), jobs: jobs)
}

func reply(_ jobs: [SlurmJob]) -> SlurmReply {
    reply(at: 0, jobs)
}

func job(_ id: String, _ state: SlurmJob.State, submitted: Int? = nil, start: Int? = nil, end: Int? = nil, name: String = "train", limit: TimeInterval? = nil, reason: String? = nil) -> SlurmJob {
    SlurmJob(id: id, name: name, state: state, submitted: submitted.map(date), start: start.map(date), end: end.map(date), nodes: "1", partition: "normal", timeLimit: limit, reason: reason)
}

func neverUpdates() -> AsyncStream<Bool> {
    AsyncStream { _ in }
}
