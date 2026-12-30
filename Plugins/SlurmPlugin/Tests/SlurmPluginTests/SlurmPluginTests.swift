import Foundation
import IsletCore
import IsletTestSupport
import SwiftUI
import Testing
@testable import SlurmPlugin

@MainActor
struct SlurmPluginTests {
    @Test func theScreenFillsTheSize() async {
        let jobs = (0..<3).map { job("\($0)", .running, start: -60, end: 3600) }
        let results = (3..<5).map { job("\($0)", .completed, start: -60, end: -30) }
        let queues: [[Result<SlurmReply, SlurmError>?]] = [
            [],
            [nil],
            [.success(reply())],
            [.failure(.loginFailed)],
            [.success(reply(at: 0, jobs))],
            [.success(reply(at: 0, jobs)), .failure(.slurmMissing), .success(reply(at: 0, Array(jobs.prefix(1))))],
            [.success(reply(at: 0, results))],
            [.success(reply(at: 0, jobs + results))],
        ]
        for queues in queues {
            let clients = queues.map { $0.map { StubSlurmClient(queue: $0) } }
            let controller = SlurmController(hosts: queues.indices.map { "cluster \($0)" }, client: ClientPerHost(clients: clients), networkUpdates: neverUpdates, awayUpdates: neverUpdates)
            for (cluster, client) in zip(controller.clusters, clients) where client != nil {
                await cluster.check()
            }
            guard let cluster = controller.clusters.first else {
                #expect(SlurmPlugin.contentSize(for: []).height == 2 * SlurmPlugin.contentPadding + SlurmPlugin.messageHeight)
                continue
            }
            func expectToFit() {
                let height = min(listHeight(of: SlurmScreen(controller: controller)), SlurmPlugin.maxListHeight)
                #expect(SlurmPlugin.contentSize(for: controller.clusters).height == 2 * SlurmPlugin.contentPadding + height)
            }
            expectToFit()
            if let row = cluster.rows?.first {
                cluster.toggleExpanded(row.id)
                expectToFit()
            }
            cluster.toggleEarlier()
            expectToFit()
        }
    }

    /// A lazy list only estimates its height until its rows are laid out in a window.
    private func listHeight(of screen: some View) -> CGFloat {
        let size = CGSize(width: SlurmPlugin.contentWidth - 2 * SlurmPlugin.contentPadding, height: 1000)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: screen.frame(width: size.width, height: size.height))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func scrollView(in view: NSView) -> NSScrollView? {
            view as? NSScrollView ?? view.subviews.lazy.compactMap(scrollView).first
        }
        return scrollView(in: host)?.documentView?.frame.height ?? 0
    }

    @Test func aLongListScrolls() async {
        let controller = SlurmController(hosts: ["cluster"], client: StubSlurmClient(queue: .success(reply((0..<500).map { job("\($0)", .running) }))), networkUpdates: neverUpdates, awayUpdates: neverUpdates)
        await controller.clusters[0].check()
        #expect(SlurmPlugin.contentSize(for: controller.clusters).height == 2 * SlurmPlugin.contentPadding + SlurmPlugin.maxListHeight)
    }

    private func register(in harness: Harness, client: any SlurmClient) async throws -> (PluginRegistry, PluginEntry, SlurmController) {
        let registry = harness.makeRegistry()
        let entry = try await registry.register(manifest: SlurmPlugin.manifest) {
            SlurmPlugin(context: $0, client: client, networkUpdates: neverUpdates, awayUpdates: neverUpdates)
        }
        return (registry, entry, try #require(entry.plugin as? SlurmPlugin).controller)
    }

    @Test func showsAndAnnouncesResults() async throws {
        let harness = Harness()
        harness.defaults.set(["cluster"], forKey: "plugin.islet.slurm.hosts")
        let client = StubSlurmClient(queue: .success(reply([job("41", .running)])))
        let (registry, entry, controller) = try await register(in: harness, client: client)
        await registry.setEnabled(true, for: entry.id)
        try await waitUntil { entry.context.pillStatus?.priority == .ambient }

        client.setQueue(.success(reply(at: 60, [job("41", .failed("Failed"), end: 50)])))
        await controller.clusters[0].check()
        #expect(entry.context.announcement?.text == "Failed: train")
        try await waitUntil { entry.context.pillStatus?.priority == .attention }

        registry.setNotchExpanded(true, by: harness)
        try await waitUntil { controller.isScreenVisible }
        registry.setNotchExpanded(false, by: harness)
        try await waitUntil { !controller.isScreenVisible }
        await registry.setEnabled(false, for: entry.id)
        #expect(client.disconnected == ["cluster"])
    }

    @Test func remembersTheSettingsAndWhatTheUserHasSeen() async throws {
        let harness = Harness()
        let client = StubSlurmClient(queue: .success(reply(at: 0, [job("41", .failed("Failed"), start: -60, end: -10), job("44", .running)])))
        let (registry, entry, controller) = try await register(in: harness, client: client)
        #expect(client.queries.isEmpty)
        await registry.setEnabled(true, for: entry.id)
        controller.add("cluster")
        controller.activeInterval = 5
        controller.awayInterval = 90
        controller.showsPill = false
        controller.announcesChanges = false
        controller.showsLastUpdate = false
        try await waitUntil { controller.seenUntil == ["cluster": date(0)] && entry.context.contentSize == SlurmPlugin.contentSize(for: controller.clusters) }
        controller.clusters[0].clearEarlier()
        client.setQueue(.success(reply(at: 20, [job("43", .completed, start: 0, end: 10, name: "seen")])))
        client.setHistory(.failure(.timedOut))
        await controller.clusters[0].check()
        // The result of the other job is missing, so the date of the look isn't enough.
        controller.clusters[0].markSeen()
        #expect(controller.seenUntil == ["cluster": date(0)])
        await registry.deactivateAll()

        client.setQueue(.success(reply(at: 60, [job("41", .failed("Failed"), start: -60, end: -10), job("42", .completed, start: 0, end: 30), job("43", .completed, start: 0, end: 10, name: "seen")])))
        try await waitUntil { ["seenUntil", "seenAt", "clearedUntil"].allSatisfy { harness.defaults.object(forKey: "plugin.islet.slurm." + $0) != nil } }
        let (nextRegistry, _, restored) = try await register(in: harness, client: client)
        #expect(restored.hosts == ["cluster"])
        #expect(restored.activeInterval == 5)
        #expect(restored.awayInterval == 90)
        #expect(!restored.showsPill)
        #expect(!restored.announcesChanges)
        #expect(!restored.showsLastUpdate)
        try await waitUntil { restored.clusters[0].rows != nil }
        #expect(restored.clusters[0].rows?.map(\.isNew) == [true, false])
        #expect(restored.clusters[0].rows?.map(\.job.id) == ["42", "43"])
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
