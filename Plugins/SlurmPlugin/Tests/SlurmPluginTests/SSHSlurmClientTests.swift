import Foundation
import IsletCore
import Testing
@testable import SlurmPlugin

struct SSHSlurmClientTests {
    private func result(_ status: Int32 = 0, output: String = "islet \(start)\n", error: String = "") -> CommandResult {
        CommandResult(status: status, output: Data(output.utf8), errorOutput: Data(error.utf8))
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SSHSlurmClientTests." + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func socket(in call: [String]) throws -> String {
        String(try #require(call.first { $0.hasPrefix("ControlPath=") }).dropFirst("ControlPath=".count))
    }

    @Test func neverPromptsAndKeepsAnOwnConnectionPerHost() async throws {
        let runner = StubRunner { _ in self.result() }
        let client = SSHSlurmClient(runner: runner)
        #expect(try await client.ask(.queue, on: "me@login.example.com") == reply())
        _ = try await client.ask(.queue, on: "other")
        await client.disconnect(from: "other")

        let calls = runner.recordedCalls
        #expect(calls[0].contains("ControlMaster=auto") && calls[0].contains("ControlPersist=600"))
        #expect(Array(calls[0].suffix(3)) == ["--", "me@login.example.com", SlurmQuery.queue.command])
        #expect(try socket(in: calls[0]) != socket(in: calls[1]))
        #expect(calls[2] == ["-O", "exit", "-o", "ControlPath=\(try socket(in: calls[1]))", "--", "other"])
        // While it connects, ssh adds 17 characters to the path, and a socket can't have more than 103.
        #expect(try socket(in: calls[0]).utf8.count + 17 <= 103)
    }

    /// ssh doesn't pass its options on to the ssh that it starts for a jump host.
    @Test func neverPromptsAtAJumpHost() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let runner = StubRunner { _ in self.result() }
        _ = try await SSHSlurmClient(runner: runner, folder: folder).ask(.queue, on: "cluster")
        let call = runner.recordedCalls[0]
        let config = call[try #require(call.firstIndex(of: "-F")) + 1]
        #expect(try String(contentsOfFile: config, encoding: .utf8).split(separator: "\n") == ["BatchMode yes", "Include ~/.ssh/config", "Include /etc/ssh/ssh_config"])
    }

    @Test func connectsAgainWhenTheOpenConnectionIsDead() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for isTimeOut in [true, false] {
            let runner = StubRunner { arguments in
                let socket = arguments.first { $0.hasPrefix("ControlPath=") }!.dropFirst("ControlPath=".count)
                if arguments.first == "-O" { try FileManager.default.removeItem(atPath: String(socket)) }
                guard FileManager.default.fileExists(atPath: String(socket)) else { return self.result() }
                if isTimeOut { throw CommandError.timedOut }
                return self.result(255, error: "mux_client_request_session: read from master failed: Broken pipe")
            }
            let client = SSHSlurmClient(runner: runner, folder: folder)
            _ = try await client.ask(.queue, on: "cluster")
            FileManager.default.createFile(atPath: try socket(in: runner.recordedCalls[0]), contents: nil)
            #expect(try await client.ask(.queue, on: "cluster") == reply())
            #expect(runner.recordedCalls.map { $0.first == "-O" } == [false, false, true, false])
        }
    }

    @Test func aSlowHistoryDoesNotCloseTheConnection() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let runner = StubRunner { arguments in
            guard arguments.last == SlurmQuery.queue.command else { throw CommandError.timedOut }
            return self.result()
        }
        let client = SSHSlurmClient(runner: runner, folder: folder)
        _ = try await client.ask(.queue, on: "cluster")
        FileManager.default.createFile(atPath: try socket(in: runner.recordedCalls[0]), contents: nil)
        await #expect(throws: SlurmError.timedOut) { try await client.ask(.history(seconds: 60), on: "cluster") }
        #expect(runner.recordedCalls.count == 2)
    }

    @Test func triesANewConnectionOnlyOnce() async throws {
        let runner = StubRunner { _ in throw CommandError.timedOut }
        await #expect(throws: SlurmError.timedOut) {
            try await SSHSlurmClient(runner: runner).ask(.queue, on: "cluster-\(UUID().uuidString)")
        }
        #expect(runner.recordedCalls.count == 1)
    }

    @Test(arguments: [
        (255, "me@login.example.com: Permission denied (publickey).", SlurmError.loginFailed),
        (255, "Received disconnect from 10.0.0.1 port 22:2: Too many authentication failures", .loginFailed),
        (255, "No ED25519 host key is known for cluster and you have requested strict checking.\nHost key verification failed.", .hostKeyRejected),
        (255, "ssh: Could not resolve hostname cluster: nodename nor servname provided, or not known\n", .connectionFailed("ssh: Could not resolve hostname cluster: nodename nor servname provided, or not known")),
        (255, "", .connectionFailed("The connection failed. Connect with ssh in a terminal to see why.")),
        (127, "sh: squeue: command not found", .slurmMissing),
        (1, "module: not found\nslurm_load_jobs error: Unable to contact slurm controller (connect failure)\n", .commandFailed("slurm_load_jobs error: Unable to contact slurm controller (connect failure)")),
        (3, "", .commandFailed("The command exited with status 3.")),
    ] as [(Int32, String, SlurmError)])
    func explainsWhatWentWrong(status: Int32, message: String, error: SlurmError) async {
        let client = SSHSlurmClient(runner: StubRunner { _ in self.result(status, error: message) })
        await #expect(throws: error) { try await client.ask(.queue, on: "cluster") }
    }

    @Test func aHostThatDoesNotRunTheCommandIsAnError() async {
        let client = SSHSlurmClient(runner: StubRunner { _ in self.result(output: "Welcome!\n") })
        await #expect(throws: SlurmError.unexpectedReply) { try await client.ask(.queue, on: "cluster") }
    }
}
