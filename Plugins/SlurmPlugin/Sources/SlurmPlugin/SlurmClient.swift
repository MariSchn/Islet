import CryptoKit
import Foundation
import IsletCore

protocol SlurmClient: Sendable {
    func ask(_ query: SlurmQuery, on host: String) async throws -> SlurmReply
    func disconnect(from host: String) async
}

enum SlurmError: LocalizedError, Equatable {
    case timedOut
    case loginFailed
    case hostKeyRejected
    case connectionFailed(String)
    case slurmMissing
    /// The message of the Slurm command.
    case commandFailed(String)
    case unexpectedReply

    init(_ result: CommandResult) {
        let errors = String(decoding: result.errorOutput, as: UTF8.self)
        let message = errors.split(whereSeparator: \.isNewline).last.map { $0.trimmingCharacters(in: .whitespaces) }
        switch result.status {
        case 255 where errors.contains("Host key verification failed"): self = .hostKeyRejected
        case 255 where errors.contains("Permission denied") || errors.contains("Too many authentication failures"): self = .loginFailed
        // ssh keeps quiet about what went wrong at a jump host.
        case 255: self = .connectionFailed(message ?? "The connection failed. Connect with ssh in a terminal to see why.")
        case 127: self = .slurmMissing
        default: self = .commandFailed(message ?? "The command exited with status \(result.status).")
        }
    }

    var errorDescription: String? {
        switch self {
        case .timedOut: "The cluster didn't answer in time."
        case .loginFailed: "Login failed. Connecting with ssh has to work without a password prompt."
        case .hostKeyRejected: "The host key is unknown or has changed. Connect with ssh in a terminal once."
        case .slurmMissing: "The Slurm commands weren't found on this host."
        case .unexpectedReply: "The host sent an unexpected reply."
        case .connectionFailed(let message), .commandFailed(let message): message
        }
    }
}

/// Runs the Slurm commands with the user's `ssh`, over one connection per host that stays open between the checks.
struct SSHSlurmClient: SlurmClient {
    private static let ssh = URL(filePath: "/usr/bin/ssh")
    private static let timeout: Duration = .seconds(30)

    let runner: any CommandRunning
    /// For the sockets and the config. Its path can't be long or contain spaces.
    let folder: URL

    init(runner: any CommandRunning = ProcessRunner(environment: ["SSH_ASKPASS_REQUIRE": "never"]), folder: URL = .temporaryDirectory) {
        self.runner = runner
        self.folder = folder
    }

    func ask(_ query: SlurmQuery, on host: String) async throws -> SlurmReply {
        let wasConnected = FileManager.default.fileExists(atPath: socket(for: host).path)
        var result = try await run(query.command, on: host)
        // The open connection can be dead, such as after the Mac slept. The history follows the queue, so then it works.
        if query == .queue, wasConnected, result == nil || result?.status == 255 {
            await disconnect(from: host)
            result = try await run(query.command, on: host)
        }
        guard let result else { throw SlurmError.timedOut }
        guard result.status == 0 else { throw SlurmError(result) }
        guard let reply = query.reply(from: String(decoding: result.output, as: UTF8.self)) else { throw SlurmError.unexpectedReply }
        return reply
    }

    func disconnect(from host: String) async {
        _ = try? await runner.run(Self.ssh, arguments: ["-O", "exit", "-o", "ControlPath=\(socket(for: host).path)", "--", host], timeout: .seconds(2))
    }

    /// `nil` after a time-out.
    private func run(_ command: String, on host: String) async throws -> CommandResult? {
        let options = [
            "ConnectTimeout=10",
            "ServerAliveInterval=15",
            "ServerAliveCountMax=2",
            "LogLevel=ERROR",
            // An own connection, so that closing it doesn't affect the user's.
            "ControlMaster=auto",
            "ControlPersist=600",
            "ControlPath=\(socket(for: host).path)",
            // The user's config for the host is meant for a terminal.
            "RemoteCommand=none",
            "PermitLocalCommand=no",
            "ClearAllForwardings=yes",
        ]
        do {
            return try await runner.run(Self.ssh, arguments: ["-T", "-a", "-x", "-F", makeConfig().path] + options.flatMap { ["-o", $0] } + ["--", host, command], timeout: Self.timeout)
        } catch CommandError.timedOut {
            return nil
        }
    }

    /// Nothing can answer a prompt. ssh only passes the config on to the ssh that it starts for a jump host, not the options,
    /// and without `BatchMode` that one would try empty passwords.
    private func makeConfig() throws -> URL {
        let file = folder.appending(path: "islet-ssh-config")
        try "BatchMode yes\nInclude ~/.ssh/config\nInclude /etc/ssh/ssh_config\n".write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    /// The path of a socket has to be short, so it can't contain the name of the host.
    private func socket(for host: String) -> URL {
        let hash = SHA256.hash(data: Data(host.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: "islet-\(hash)")
    }
}
