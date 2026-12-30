import Foundation
import IsletCore
import Testing

struct ProcessRunnerTests {
    private let shell = URL(filePath: "/bin/sh")

    @Test func collectsOutputAndStatus() async throws {
        let result = try await ProcessRunner().run(shell, arguments: ["-c", "echo out; echo err >&2; exit 3"], timeout: .seconds(10))
        #expect(result == CommandResult(status: 3, output: Data("out\n".utf8), errorOutput: Data("err\n".utf8)))
    }

    @Test func addsItsVariablesToTheEnvironment() async throws {
        let result = try await ProcessRunner(environment: ["ISLET_TEST": "yes"]).run(shell, arguments: ["-c", "echo $ISLET_TEST $HOME"], timeout: .seconds(10))
        #expect(String(decoding: result.output, as: UTF8.self) == "yes \(ProcessInfo.processInfo.environment["HOME"] ?? "")\n")
    }

    @Test func stopsACommandAfterTheTimeout() async {
        let start = ContinuousClock.now
        await #expect(throws: CommandError.self) {
            try await ProcessRunner().run(URL(filePath: "/bin/sleep"), arguments: ["10"], timeout: .milliseconds(200))
        }
        #expect(ContinuousClock.now - start < .seconds(8))
    }

    @Test func killsACommandThatIgnoresTermination() async {
        let start = ContinuousClock.now
        await #expect(throws: CommandError.self) {
            try await ProcessRunner().run(shell, arguments: ["-c", "trap '' TERM; sleep 6; sleep 6"], timeout: .milliseconds(200))
        }
        #expect(ContinuousClock.now - start < .seconds(10))
    }
}
