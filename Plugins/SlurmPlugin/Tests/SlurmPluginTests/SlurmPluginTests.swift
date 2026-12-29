import Foundation
import IsletCore
import IsletTestSupport
import Testing
@testable import SlurmPlugin

@MainActor
struct SlurmPluginTests {
    @Test func theScreenFillsTheSize() async {
        let jobs = (0..<3).map { job("\($0)", .running, start: -60, end: 3600) }
        let queues: [[Result<SlurmReply, SlurmError>?]] = [
            [],
            [nil],
            [.success(reply())],
            [.failure(.loginFailed)],
            [.success(reply(at: 0, jobs))],
            [.success(reply(at: 0, jobs)), .failure(.slurmMissing), .success(reply(at: 0, Array(jobs.prefix(1))))],
        ]
        for queues in queues {
            let clients = queues.map { $0.map { StubSlurmClient(queue: $0) } }
            let controller = SlurmController(hosts: queues.indices.map { "cluster \($0)" }, client: ClientPerHost(clients: clients), networkUpdates: neverUpdates, awayUpdates: neverUpdates)
            for (cluster, client) in zip(controller.clusters, clients) where client != nil {
                await cluster.check()
            }
            let size = SlurmPlugin.contentSize(forRowCounts: controller.clusters.map { $0.rows?.count ?? 0 })
            if controller.clusters.isEmpty {
                #expect(size.height == 2 * SlurmPlugin.contentPadding + SlurmPlugin.messageHeight)
            } else {
                #expect(abs(unusedHeight(of: size, showing: SlurmScreen(controller: controller))) <= 1)
            }
        }
    }

    @Test func aLongListScrolls() {
        #expect(SlurmPlugin.contentSize(forRowCounts: [500]).height == 2 * SlurmPlugin.contentPadding + SlurmPlugin.maxListHeight)
    }

    @Test func remembersTheSettingsAndWhatTheUserHasSeen() async throws {
        let harness = Harness()
        let client = StubSlurmClient(queue: .success(reply(at: 0, [job("41", .failed("Failed"), start: -60, end: -10)])))
        func register() async throws -> (PluginRegistry, PluginEntry, SlurmController) {
            let registry = harness.makeRegistry()
            let entry = try await registry.register(manifest: SlurmPlugin.manifest) {
                SlurmPlugin(context: $0, client: client, networkUpdates: neverUpdates, awayUpdates: neverUpdates)
            }
            return (registry, entry, try #require(entry.plugin as? SlurmPlugin).controller)
        }

        let (registry, entry, controller) = try await register()
        #expect(client.queries.isEmpty)
        await registry.setEnabled(true, for: entry.id)
        controller.add("cluster")
        controller.activeInterval = 5
        controller.awayInterval = 90
        controller.showsPill = false
        controller.announcesChanges = false
        try await waitUntil { entry.context.contentSize == SlurmPlugin.contentSize(forRowCounts: [1]) && controller.seenUntil == ["cluster": date(0)] }
        await registry.deactivateAll()

        client.setQueue(.success(reply(at: 60, [job("41", .failed("Failed"), start: -60, end: -10), job("42", .completed, start: 0, end: 30)])))
        try await waitUntil { harness.defaults.object(forKey: "plugin.islet.slurm.seenUntil") != nil }
        let (nextRegistry, _, restored) = try await register()
        #expect(restored.hosts == ["cluster"])
        #expect(restored.activeInterval == 5)
        #expect(restored.awayInterval == 90)
        #expect(!restored.showsPill)
        #expect(!restored.announcesChanges)
        try await waitUntil { restored.clusters[0].rows != nil }
        #expect(restored.clusters[0].rows?.map(\.isNew) == [true, false])
        #expect(restored.clusters[0].rows?.map(\.job.id) == ["42", "41"])
        await nextRegistry.deactivateAll()
    }
}

/// Answers each host, in alphabetical order, with a client of its own.
private struct ClientPerHost: SlurmClient {
    var clients: [StubSlurmClient?]

    private func client(for host: String) -> StubSlurmClient {
        clients[Int(host.split(separator: " ")[1])!]!
    }

    func ask(_ query: SlurmQuery, on host: String) async throws -> SlurmReply {
        try await client(for: host).ask(query, on: host)
    }

    func disconnect(from host: String) async {}
}
