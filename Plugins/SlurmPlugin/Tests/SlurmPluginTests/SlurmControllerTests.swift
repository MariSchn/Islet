import Foundation
import IsletCore
import IsletTestSupport
import Testing
@testable import SlurmPlugin

@MainActor
struct SlurmControllerTests {
    private func makeController(_ client: StubSlurmClient, hosts: [String] = ["cluster"], announcesChanges: Bool = true, networkUpdates: @escaping NetworkUpdates = neverUpdates, awayUpdates: @escaping AwayUpdates = neverUpdates, announce: @escaping @MainActor (PillAnnouncement) -> Void = { _ in }) -> SlurmController {
        SlurmController(hosts: hosts, announcesChanges: announcesChanges, client: client, networkUpdates: networkUpdates, awayUpdates: awayUpdates, announce: announce)
    }

    @Test func checksLessOftenWhileTheUserIsAway() async throws {
        let (updates, continuation) = AsyncStream<Bool>.makeStream()
        let controller = makeController(StubSlurmClient(), awayUpdates: { updates })
        controller.start()
        #expect(controller.clusters[0].interval == 15)
        continuation.yield(true)
        try await waitUntil { controller.clusters[0].interval == 300 }
        controller.awayInterval = 600
        #expect(controller.clusters[0].interval == 600)
        controller.add("other")
        #expect(controller.clusters[1].interval == 600)
        continuation.yield(false)
        try await waitUntil { controller.clusters[0].interval == 15 }
        controller.activeInterval = 0
        #expect(controller.clusters[0].interval == 1)
        // Longer times would crash `Duration`.
        controller.activeInterval = .greatestFiniteMagnitude
        #expect(controller.clusters[0].interval == 1_000_000)
        await controller.stop()
    }

    @Test func resultsAreSeenOnceTheScreenClosesAfterALook() async throws {
        let client = StubSlurmClient(queue: .success(reply(at: 0, [job("41", .running)])))
        var now = date(0)
        let controller = SlurmController(hosts: ["cluster"], client: client, networkUpdates: neverUpdates, awayUpdates: neverUpdates, now: { now })
        await controller.clusters[0].check()
        #expect(controller.pillStatus?.priority == .ambient)
        client.setQueue(.success(reply(at: 60, [job("41", .failed("Failed"), start: 0, end: 50)])))
        await controller.clusters[0].check()
        #expect(controller.pillStatus?.priority == .attention)
        // The pointer only crosses the notch.
        controller.isScreenVisible = true
        now += 0.5
        controller.isScreenVisible = false
        #expect(controller.pillStatus?.priority == .attention)
        #expect(controller.seenUntil == ["cluster": date(0)])
        controller.isScreenVisible = true
        now += 1
        #expect(controller.pillStatus != nil)
        controller.isScreenVisible = false
        #expect(controller.pillStatus == nil)
        #expect(controller.seenUntil == ["cluster": date(60)])
    }

    @Test func aResultThatArrivesJustBeforeTheScreenClosesStaysNew() async throws {
        let client = StubSlurmClient(queue: .success(reply(at: 0, [job("41", .running)])))
        var now = date(0)
        let controller = SlurmController(hosts: ["cluster"], client: client, networkUpdates: neverUpdates, awayUpdates: neverUpdates, now: { now })
        await controller.clusters[0].check()
        controller.isScreenVisible = true
        now += 10
        client.setQueue(.success(reply(at: 10, [job("41", .failed("Failed"), end: 5)])))
        await controller.clusters[0].check()
        now += 0.5
        controller.isScreenVisible = false
        #expect(controller.pillStatus?.priority == .attention)
        // Later checks with the same result don't count as new ones.
        controller.isScreenVisible = true
        now += 1
        await controller.clusters[0].check()
        controller.isScreenVisible = false
        #expect(controller.pillStatus == nil)
    }

    @Test func thePillWarnsWhenAClusterWithActiveJobsStopsAnswering() async {
        let client = StubSlurmClient(queue: .success(reply(at: 0, [job("41", .running)])))
        let controller = makeController(client)
        await controller.clusters[0].check()
        client.setQueue(.failure(.loginFailed))
        await controller.clusters[0].check()
        #expect(controller.pillStatus?.systemImage == "server.rack")
        await controller.clusters[0].check()
        #expect(controller.pillStatus?.systemImage == "exclamationmark.triangle")
        #expect(controller.pillStatus?.text == "1 running · not up to date")

        client.setQueue(.success(reply(at: 60, [job("41", .completed, start: 0, end: 50)])))
        await controller.clusters[0].check()
        #expect(controller.pillStatus?.systemImage == "server.rack")
        client.setQueue(.failure(.loginFailed))
        await controller.clusters[0].check()
        await controller.clusters[0].check()
        #expect(controller.pillStatus?.systemImage == "server.rack")
    }

    @Test func theUserCanTurnOffThePillAndTheAnnouncements() async throws {
        for isOn in [true, false] {
            let client = StubSlurmClient(queue: .success(reply(at: 0, [job("41", .queued)])))
            var announcements: [String] = []
            let controller = makeController(client, announcesChanges: isOn, announce: { announcements.append($0.text) })
            controller.showsPill = isOn
            await controller.clusters[0].check()
            client.setQueue(.success(reply(at: 60, [job("41", .running, start: 50)])))
            await controller.clusters[0].check()
            #expect((controller.pillStatus != nil) == isOn)
            #expect(announcements == (isOn ? ["Started: train"] : []))
        }
    }

    @Test func aClusterIsDisconnectedWhenItIsRemovedAndWhenThePluginStops() async throws {
        let client = StubSlurmClient()
        let controller = makeController(client, hosts: ["one", "two"])
        controller.start()
        controller.add("three")
        controller.add("three")
        #expect(controller.hosts == ["one", "two", "three"])
        try await waitUntil { controller.clusters.allSatisfy { $0.rows != nil } }
        controller.remove("two")
        #expect(controller.hosts == ["one", "three"])
        #expect(Set(controller.seenUntil.keys) == ["one", "three"])
        try await waitUntil { client.disconnected == ["two"] }
        await controller.stop()
        #expect(Set(client.disconnected) == ["one", "two", "three"])
    }
}
