import IsletCore
import SwiftUI

@MainActor
public final class GitHubPlugin: IsletPlugin {
    public static let manifest = PluginManifest(id: "islet.github", displayName: "GitHub", systemImage: "arrow.triangle.pull", summary: "Your pull requests and review requests with their checks.", tint: Color(red: 0.25, green: 0.27, blue: 0.31))
    static let contentWidth: CGFloat = 480
    static let contentPadding: CGFloat = 12
    static let messageHeight: CGFloat = 84
    static let sectionHeaderHeight: CGFloat = 24
    static let sectionSpacing: CGFloat = 8
    static let rowHeight: CGFloat = 50
    /// The half row shows that the list goes on.
    static let maxVisibleRows: CGFloat = 6.5

    static func contentSize(for snapshot: GitHubSnapshot?) -> CGSize {
        guard let snapshot, !snapshot.isEmpty else {
            return CGSize(width: contentWidth, height: 2 * contentPadding + messageHeight)
        }
        var height = 2 * contentPadding - sectionSpacing
        var rowsLeft = maxVisibleRows
        for count in [snapshot.mine.count, snapshot.reviewRequested.count] where count > 0 && rowsLeft > 0 {
            let rows = min(CGFloat(count), rowsLeft)
            height += sectionSpacing + sectionHeaderHeight + rows * rowHeight
            rowsLeft -= rows
        }
        return CGSize(width: contentWidth, height: height)
    }

    static let showsPillKey = "showsPill"

    let controller: GitHubController

    public convenience init(context: PluginContext) {
        self.init(context: context, client: GhClient())
    }

    init(context: PluginContext, client: any GitHubClient, networkUpdates: @escaping NetworkUpdates = NetworkStatus.updates) {
        let settings = context.settings
        let controller = GitHubController(
            client: client,
            showsPill: settings.value(forKey: Self.showsPillKey) ?? true,
            networkUpdates: networkUpdates,
            logger: context.logger
        )
        self.controller = controller
        context.derive(\.contentSize) { Self.contentSize(for: controller.phase.snapshot) }
        context.derive(\.pillStatus) { controller.pillStatus }
        context.observe({ controller.showsPill }) { settings.set($0, forKey: Self.showsPillKey) }
        var previous: GitHubSnapshot?
        context.observe({ controller.phase }) { [unowned context] phase in
            guard let current = phase.snapshot else { return }
            defer { previous = current }
            if let announcement = GitHubChanges.announcement(from: previous, to: current) {
                context.announce(announcement)
            }
        }
        context.observe({ [unowned context] in context.isScreenVisible }) { controller.isScreenVisible = $0 }
    }

    public func activate() async throws {
        controller.start()
    }

    public func deactivate() async {
        controller.stop()
    }

    public func makeScreen() -> AnyView {
        AnyView(GitHubScreen(controller: controller))
    }

    public func makeSettingsView() -> AnyView? {
        AnyView(GitHubSettings(controller: controller))
    }
}

private struct GitHubSettings: View {
    @Bindable var controller: GitHubController

    var body: some View {
        Section {
            Toggle(isOn: $controller.showsPill) {
                SettingLabel("Show the status of your checks in the collapsed notch", info: "A ring with the CI state of your pull requests. It turns orange when checks fail or someone requests your review.")
            }
        } header: {
            Text("Collapsed Notch")
        }
    }
}
