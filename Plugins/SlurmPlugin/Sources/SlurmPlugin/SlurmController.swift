import Foundation
import IsletCore
import Observation
import os

@MainActor
@Observable
final class SlurmController {
    private(set) var clusters: [ClusterMonitor] = []
    /// The hosts from the SSH config.
    private(set) var knownHosts: [String] = []
    /// The seconds between two checks while someone uses the Mac.
    var activeInterval: TimeInterval {
        didSet { updateIntervals() }
    }
    var awayInterval: TimeInterval {
        didSet { updateIntervals() }
    }
    var showsPill: Bool
    var announcesChanges: Bool
    var showsLastUpdate: Bool
    var isScreenVisible = false {
        didSet {
            guard isScreenVisible != oldValue else { return }
            for cluster in clusters {
                if isScreenVisible {
                    cluster.refresh(ifOlderThan: cluster.error == nil ? 5 : 30)
                } else {
                    cluster.markSeen()
                }
            }
        }
    }

    @ObservationIgnored private let client: any SlurmClient
    @ObservationIgnored private let networkUpdates: NetworkUpdates
    @ObservationIgnored private let awayUpdates: AwayUpdates
    @ObservationIgnored private let logger: Logger
    @ObservationIgnored private let announce: @MainActor (PillAnnouncement) -> Void
    @ObservationIgnored private var isAway = false
    @ObservationIgnored private var networkTask: Task<Void, Never>?
    @ObservationIgnored private var awayTask: Task<Void, Never>?

    init(
        hosts: [String],
        seenUntil: [String: Date] = [:],
        activeInterval: TimeInterval = 15,
        awayInterval: TimeInterval = 300,
        showsPill: Bool = true,
        announcesChanges: Bool = true,
        showsLastUpdate: Bool = true,
        client: any SlurmClient,
        networkUpdates: @escaping NetworkUpdates = NetworkStatus.updates,
        awayUpdates: @escaping AwayUpdates = UserPresence.awayUpdates,
        logger: Logger = Logger(subsystem: "Islet", category: "islet.slurm"),
        announce: @escaping @MainActor (PillAnnouncement) -> Void = { _ in }
    ) {
        self.activeInterval = activeInterval
        self.awayInterval = awayInterval
        self.showsPill = showsPill
        self.announcesChanges = announcesChanges
        self.showsLastUpdate = showsLastUpdate
        self.client = client
        self.networkUpdates = networkUpdates
        self.awayUpdates = awayUpdates
        self.logger = logger
        self.announce = announce
        clusters = hosts.map { makeCluster($0, seenUntil: seenUntil[$0]) }
    }

    var hosts: [String] {
        clusters.map(\.host)
    }

    var seenUntil: [String: Date] {
        Dictionary(uniqueKeysWithValues: clusters.compactMap { cluster in cluster.seenUntil.map { (cluster.host, $0) } })
    }

    var pillStatus: PillStatus? {
        guard showsPill else { return nil }
        var status = SlurmPill.status(for: clusters.flatMap { $0.rows ?? [] })
        if clusters.contains(where: \.hasOutdatedJobs) {
            status?.systemImage = "exclamationmark.triangle"
            status?.text += " · not up to date"
        }
        return status
    }

    func start() {
        guard networkTask == nil else { return }
        clusters.forEach { $0.start() }
        networkTask = Task { [weak self, networkUpdates] in
            for await isOnline in networkUpdates() where isOnline {
                self?.retryFailedChecks()
            }
        }
        awayTask = Task { [weak self, awayUpdates] in
            for await isAway in awayUpdates() {
                self?.isAway = isAway
                self?.updateIntervals()
            }
        }
    }

    func stop() async {
        networkTask?.cancel()
        awayTask?.cancel()
        networkTask = nil
        awayTask = nil
        await withTaskGroup(of: Void.self) { group in
            for cluster in clusters {
                group.addTask { await cluster.stop() }
            }
        }
    }

    func add(_ host: String) {
        guard !hosts.contains(host) else { return }
        let cluster = makeCluster(host, seenUntil: nil)
        clusters.append(cluster)
        if networkTask != nil { cluster.start() }
    }

    func remove(_ host: String) {
        guard let index = clusters.firstIndex(where: { $0.host == host }) else { return }
        let cluster = clusters.remove(at: index)
        Task { await cluster.stop() }
    }

    func reloadKnownHosts() {
        knownHosts = SSHConfig.hosts()
    }

    private var interval: TimeInterval {
        min(max(isAway ? awayInterval : activeInterval, 1), 1_000_000)
    }

    private func updateIntervals() {
        clusters.forEach { $0.interval = interval }
    }

    private func retryFailedChecks() {
        for cluster in clusters where cluster.error != nil {
            cluster.refresh(ifOlderThan: 5)
        }
    }

    private func makeCluster(_ host: String, seenUntil: Date?) -> ClusterMonitor {
        ClusterMonitor(host: host, client: client, interval: interval, seenUntil: seenUntil, logger: logger) { [weak self] changes in
            guard let self, announcesChanges, let announcement = JobChange.announcement(for: changes) else { return }
            announce(announcement)
        }
    }
}
