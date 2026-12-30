import Foundation
import Testing
@testable import SlurmPlugin

struct SlurmQueryTests {
    @Test func readsTheQueue() throws {
        let output = """
            Welcome to the cluster | please read the news
            islet 1800000100
            1:00:00|Priority|41|PENDING|1799999000|1800003600|1800007200|4|normal|train
            1-00:00:00|None|42_3|RUNNING|1799999000|1800000000|1800086400|1|debug|sweep | lr=3e-4
            UNLIMITED|JobHeldUser|43|PENDING|1800000000|N/A|N/A|1|long|held
            30:00|None|44|REVOKED|1800000000|N/A|N/A|1|long|elsewhere
            1:00:00|None|45|COMPLETING|1799999000|1800000000|1800000090|1|normal|train
            1:00:00|None|46|CANCELLED|1799999000|1800000050|1800000050|1|normal|train
            1:00:00|None|47|CANCELLED|1799999000|1800000000|1800000050|1|normal|train
            CLUSTER: other
            """
        let reply = try #require(SlurmQuery.queue.reply(from: output))
        #expect(reply.date == date(100))
        #expect(reply.jobs == [
            SlurmJob(id: "41", name: "train", state: .queued, submitted: date(-1000), start: date(3600), end: date(7200), nodes: "4", partition: "normal", timeLimit: 3600, reason: "Priority"),
            SlurmJob(id: "42_3", name: "sweep | lr=3e-4", state: .running, submitted: date(-1000), start: date(0), end: date(86400), nodes: "1", partition: "debug", timeLimit: 86400),
            SlurmJob(id: "43", name: "held", state: .queued, submitted: date(0), nodes: "1", partition: "long", reason: "JobHeldUser"),
            job("45", .running, submitted: -1000, start: 0, limit: 3600),
            job("46", .cancelled, submitted: -1000, end: 50, limit: 3600),
            job("47", .cancelled, submitted: -1000, start: 0, end: 50, limit: 3600),
        ])
    }

    @Test func readsTheHistory() throws {
        let output = """
            islet 1800000100
            41|COMPLETED|1799999990|1800000000|1800000060|1|normal|train
            42|CANCELLED by 1000|1800000000|None|1800000060|1|normal|train
            43|PENDING|1800000000|Unknown|Unknown|1|normal|train
            """
        let jobs = try #require(SlurmQuery.history(seconds: 60).reply(from: output)).jobs
        #expect(jobs == [job("41", .completed, submitted: -10, start: 0, end: 60), job("42", .cancelled, submitted: 0, end: 60), job("43", .queued, submitted: 0)])
    }

    @Test func aReplyWithoutTheMarkerIsNotAnEmptyQueue() {
        #expect(SlurmQuery.queue.reply(from: "This account is only for file transfers.\n") == nil)
        #expect(SlurmQuery.queue.reply(from: "islet 1800000000\n") == reply())
    }

    @Test func startupFilesCanPrintAnUnfinishedLine() async throws {
        let cluster = try FakeCluster(jobs: ["41|\(start)||0|3600|COMPLETED|1|normal|Priority|train"], time: start)
        let output = try await cluster.run(URL(filePath: "/usr/bin/ssh"), arguments: ["printf title; " + SlurmQuery.queue.command], timeout: .seconds(10)).output
        #expect(SlurmQuery.queue.reply(from: String(decoding: output, as: UTF8.self)) == reply([job("41", .queued, submitted: 0, limit: 3600, reason: "Priority")]))
    }

    @Test(arguments: [
        ("CONFIGURING", SlurmJob.State.running),
        ("COMPLETING", .running),
        ("SUSPENDED", .running),
        ("REQUEUED", .queued),
        ("SPECIAL_EXIT", .queued),
        ("FAILED", .failed("Failed")),
        ("TIMEOUT", .failed("Time limit reached")),
        ("OUT_OF_MEMORY", .failed("Out of memory")),
        ("NODE_FAIL", .failed("Node failed")),
        ("PREEMPTED", .failed("Preempted")),
    ])
    func mapsTheStatesOfSlurm(name: String, state: SlurmJob.State) {
        #expect(SlurmJob.State(slurmState: Substring(name)) == state)
    }

    @Test(arguments: [("41", 1), ("41_7", 1), ("41_[7]", 1), ("41_[0-4]", 5), ("41_[0-4%2]", 5), ("41_[1,3,5-9]", 7), ("41_[0-10:5,20%3]", 4)])
    func countsTheTasksOfAJobArray(id: String, count: Int) {
        #expect(job(id, .queued).taskCount == count)
        #expect(job(id, .queued).arrayID == "41")
    }

    /// The command has to survive the quoting rules of every login shell.
    @Test(arguments: ["sh", "bash", "zsh", "dash", "ksh", "csh", "tcsh"])
    func theCommandsRunInAnyLoginShell(shell: String) async throws {
        let cluster = try FakeCluster(jobs: [
            "41|\(start)|\(start)|60|1800|OUT_OF_MEMORY|2|hidden|Priority|it's | $HOME",
            "42_0|\(start)|\(start + 50)|60|90000|COMPLETED|1|normal|Resources|sweep",
            "42_1|\(start)|\(start + 400)|60|90000|COMPLETED|1|normal|Resources|sweep",
            "42_2|\(start)|\(start + 500)|60|90000|COMPLETED|1|normal|Resources|sweep",
            "43|\(start)||90|3600|CANCELLED|1|normal|Priority|train",
        ], time: start + 100, shell: "/bin/\(shell)")
        let client = SSHSlurmClient(runner: cluster, folder: cluster.folder)
        let failed = SlurmJob(id: "41", name: "it's | $HOME", state: .failed("Out of memory"), submitted: date(0), start: date(0), end: date(60), nodes: "2", partition: "hidden", timeLimit: 1800)

        #expect(try await client.ask(.queue, on: "cluster") == reply(at: 100, [
            failed,
            job("42_0", .running, submitted: 0, start: 50, end: 90050, name: "sweep", limit: 90000),
            job("43", .cancelled, submitted: 0, end: 90, limit: 3600),
            job("42_[1-2]", .queued, submitted: 0, start: 400, end: 90400, name: "sweep", limit: 90000, reason: "Resources"),
        ]))
        try cluster.setTime(start + 1000)
        #expect(try await client.ask(.history(seconds: 600), on: "cluster") == reply(at: 1000, [
            job("42_1", .completed, submitted: 0, start: 400, end: 460, name: "sweep"),
            job("42_2", .completed, submitted: 0, start: 500, end: 560, name: "sweep"),
        ]))
    }
}
