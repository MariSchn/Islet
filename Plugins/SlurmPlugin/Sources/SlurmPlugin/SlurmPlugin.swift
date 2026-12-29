import IsletCore
import SwiftUI

@MainActor
public final class SlurmPlugin: IsletPlugin {
    public static let manifest = PluginManifest(id: "islet.slurm", displayName: "Slurm", systemImage: "server.rack", summary: "Your jobs on Slurm clusters, over SSH.", tint: .blue, isEnabledByDefault: false)
    static let contentWidth: CGFloat = 480
    static let contentPadding: CGFloat = 12
    static let messageHeight: CGFloat = 96
    static let sectionHeaderHeight: CGFloat = 18
    static let sectionSpacing: CGFloat = 8
    static let rowHeight: CGFloat = 40
    static let maxListHeight: CGFloat = 300

    /// The size for the number of rows of each cluster. A cluster without rows shows a message instead.
    static func contentSize(forRowCounts counts: [Int]) -> CGSize {
        guard !counts.isEmpty else { return CGSize(width: contentWidth, height: 2 * contentPadding + messageHeight) }
        let height = CGFloat(counts.count) * sectionHeaderHeight
            + CGFloat(counts.count - 1) * sectionSpacing
            + CGFloat(counts.reduce(0) { $0 + max($1, 1) }) * rowHeight
        return CGSize(width: contentWidth, height: 2 * contentPadding + min(height, maxListHeight))
    }

    private static let hostsKey = "hosts"
    private static let seenUntilKey = "seenUntil"
    private static let activeIntervalKey = "activeInterval"
    private static let awayIntervalKey = "awayInterval"
    private static let showsPillKey = "showsPill"
    private static let announcesChangesKey = "announcesChanges"
    private static let showsLastUpdateKey = "showsLastUpdate"

    let controller: SlurmController

    public convenience init(context: PluginContext) {
        self.init(context: context, client: SSHSlurmClient())
    }

    init(context: PluginContext, client: any SlurmClient, networkUpdates: @escaping NetworkUpdates = NetworkStatus.updates, awayUpdates: @escaping AwayUpdates = UserPresence.awayUpdates) {
        let settings = context.settings
        let controller = SlurmController(
            hosts: settings.value(forKey: Self.hostsKey) ?? [],
            seenUntil: settings.value(forKey: Self.seenUntilKey) ?? [:],
            activeInterval: settings.value(forKey: Self.activeIntervalKey) ?? 15,
            awayInterval: settings.value(forKey: Self.awayIntervalKey) ?? 300,
            showsPill: settings.value(forKey: Self.showsPillKey) ?? true,
            announcesChanges: settings.value(forKey: Self.announcesChangesKey) ?? true,
            showsLastUpdate: settings.value(forKey: Self.showsLastUpdateKey) ?? true,
            client: client,
            networkUpdates: networkUpdates,
            awayUpdates: awayUpdates,
            logger: context.logger
        ) { [unowned context] in context.announce($0) }
        self.controller = controller
        context.derive(\.contentSize) { Self.contentSize(forRowCounts: controller.clusters.map { $0.rows?.count ?? 0 }) }
        context.derive(\.pillStatus) { controller.pillStatus }
        context.observe({ controller.hosts }) { settings.set($0, forKey: Self.hostsKey) }
        context.observe({ controller.seenUntil }) { settings.set($0, forKey: Self.seenUntilKey) }
        context.observe({ controller.activeInterval }) { settings.set($0, forKey: Self.activeIntervalKey) }
        context.observe({ controller.awayInterval }) { settings.set($0, forKey: Self.awayIntervalKey) }
        context.observe({ controller.showsPill }) { settings.set($0, forKey: Self.showsPillKey) }
        context.observe({ controller.announcesChanges }) { settings.set($0, forKey: Self.announcesChangesKey) }
        context.observe({ controller.showsLastUpdate }) { settings.set($0, forKey: Self.showsLastUpdateKey) }
        context.observe({ [unowned context] in context.isScreenVisible }) { controller.isScreenVisible = $0 }
    }

    public func activate() async throws {
        controller.start()
    }

    public func deactivate() async {
        await controller.stop()
    }

    public func makeScreen() -> AnyView {
        AnyView(SlurmScreen(controller: controller))
    }

    public func makeSettingsView() -> AnyView? {
        AnyView(SlurmSettings(controller: controller))
    }
}
