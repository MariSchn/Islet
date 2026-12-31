import Foundation
import IsletCore
import Observation
import os

/// Keeps the sessions of a T3 Code server up to date.
@MainActor
@Observable
final class T3Connection: Identifiable {
    enum Status: Equatable {
        case connecting
        case connected
        case unreachable(String)
        /// Trying again won't help until the user has done something.
        case refused(String)

        var error: String? {
            switch self {
            case .connecting, .connected: nil
            case .unreachable(let error), .refused(let error): error
            }
        }

        var refusal: String? {
            if case .refused(let error) = self { return error }
            return nil
        }
    }

    let server: T3Server
    /// What T3 Code calls the machine.
    private(set) var host: String
    private(set) var status = Status.connecting

    nonisolated var id: String { server.address.absoluteString }

    @ObservationIgnored private let store: AgentSessionStore
    @ObservationIgnored private let updates: T3Updates
    @ObservationIgnored private let networkUpdates: NetworkUpdates
    @ObservationIgnored private let logger: Logger
    @ObservationIgnored private var directories: [String: String] = [:]
    @ObservationIgnored private var networkTask: Task<Void, Never>?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(server: T3Server, store: AgentSessionStore, updates: @escaping T3Updates = T3Server.updates, networkUpdates: @escaping NetworkUpdates = NetworkStatus.updates, logger: Logger = Logger()) {
        self.server = server
        self.store = store
        self.updates = updates
        self.networkUpdates = networkUpdates
        self.logger = logger
        host = server.hostName
    }

    func start() {
        guard networkTask == nil else { return }
        connect()
        // An open connection doesn't notice by itself that the network has changed.
        networkTask = Task { [weak self, networkUpdates] in
            for await isOnline in networkUpdates().dropFirst() where isOnline && !Task.isCancelled { self?.connect() }
        }
    }

    func stop() {
        networkTask?.cancel()
        networkTask = nil
        task?.cancel()
        task = nil
        status = .connecting
    }

    private func connect() {
        task?.cancel()
        task = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                let start = ContinuousClock.now
                await self?.follow()
                failures = start.duration(to: .now) > .seconds(60) ? 0 : failures + 1
                try? await Task.sleep(for: .seconds(min(pow(2, Double(failures)), 300)))
            }
        }
    }

    private func follow() async {
        do {
            for try await update in updates(server) {
                guard !Task.isCancelled else { return }
                apply(update)
            }
        } catch {
            guard !Task.isCancelled else { return }
            fail(error)
        }
    }

    private func apply(_ update: T3Update) {
        switch update {
        case .host(let name):
            host = name
        case .list(let threads, let projects):
            status = .connected
            directories = Dictionary(projects.map { ($0.id, $0.workspaceRoot) }, uniquingKeysWith: { $1 })
            store.replaceT3Sessions(of: id, on: [server.hostName, host], with: threads.compactMap(session))
        case .thread(let thread):
            if let session = session(for: thread) {
                store.updateT3Session(session)
            } else {
                store.removeT3Session(thread.id)
            }
        case .removedThread(let id):
            store.removeT3Session(id)
        case .project(let project):
            directories[project.id] = project.workspaceRoot
        }
    }

    private func session(for thread: T3Thread) -> AgentSession? {
        thread.session(on: host, of: id, in: directories[thread.projectId])
    }

    private func fail(_ error: any Error) {
        logger.error("The connection to a T3 Code server failed: \(error, privacy: .private)")
        // It can drop for a moment, for example when the server restarts.
        guard status != .connected else {
            status = .connecting
            return
        }
        switch error {
        case T3Error.keyRejected: status = .refused("\(host) doesn't accept Islet's key. Run the command from Settings › Agents there again.")
        case T3Error.unsupportedVersion, is DecodingError: status = .refused("Islet can't read the sessions of T3 Code on \(host). Update both to their latest version.")
        case T3Error.failed(let message): status = .unreachable(message)
        case URLError.badServerResponse: status = .unreachable("T3 Code doesn't answer on \(host). Is it running?")
        default: status = .unreachable(error.localizedDescription)
        }
        store.markT3SessionsUnreachable(of: id)
    }
}
