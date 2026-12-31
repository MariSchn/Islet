import AppKit
import IsletCore
import SwiftUI

@MainActor
public final class AgentsPlugin: IsletPlugin {
    public static let manifest = PluginManifest(id: "islet.agents", displayName: "Agents", systemImage: "terminal", summary: "Follow your coding agents and answer them from the notch.", tint: .purple)
    static let contentWidth: CGFloat = 520
    static let contentPadding: CGFloat = 12
    static let emptyContentHeight: CGFloat = 130
    static let errorHeight: CGFloat = 30
    static let errorSpacing: CGFloat = 6
    static let maxListHeight: CGFloat = 420

    static func contentSize(for controller: AgentsController) -> CGSize {
        let sessions = controller.listedSessions
        guard !sessions.isEmpty else { return CGSize(width: contentWidth, height: emptyContentHeight) }
        let error = controller.listError == nil ? 0 : errorHeight + errorSpacing
        // The measured views read these, too, but SwiftUI keeps that to itself.
        _ = (controller.openedSessionID, controller.begunAnswers, controller.display.historyLength)
        let list = NSHostingView(rootView: SessionList(sessions: sessions, controller: controller).frame(width: contentWidth - 2 * contentPadding)).fittingSize.height
        return CGSize(width: contentWidth, height: 2 * contentPadding + error + min(list, maxListHeight))
    }

    private static let tokenKey = "hookToken"
    private static let remoteTokenKey = "remoteHookToken"
    private static let t3ServersKey = "t3Servers"
    private static let usageKey = "showUsage"
    private static let codexPermissionsInTerminalKey = "codexPermissionsInTerminal"
    private static let usagePriorityKey = "usagePriority"
    private static let pillContentKey = "pillContent"
    private static let historyLengthKey = "historyLength"
    private static let alertKeys: [(key: String, value: WritableKeyPath<AlertSettings, Bool>)] = [
        ("attentionSound", \.attentionSound),
        ("attentionNotification", \.attentionNotification),
        ("finishedSound", \.finishedSound),
        ("finishedNotification", \.finishedNotification),
        ("announcesInNotch", \.announcesInNotch),
    ]
    private static let displayKeys: [(key: String, value: WritableKeyPath<DisplaySettings, Bool>)] = [
        ("showFiveHourLimit", \.showsFiveHourLimit),
        ("showWeeklyLimit", \.showsWeeklyLimit),
        ("showUsageResetTimes", \.showsResetTimes),
        ("pillShowsWorking", \.pillShowsWorking),
        ("pillShowsFinished", \.pillShowsFinished),
        ("ringKeepsFinishedSessions", \.ringKeepsFinishedSessions),
    ]

    private let context: PluginContext
    let controller: AgentsController

    public init(context: PluginContext) {
        self.context = context
        let settings = context.settings
        let token = Self.storedToken(forKey: Self.tokenKey, in: settings)
        let remoteToken = Self.storedToken(forKey: Self.remoteTokenKey, in: settings)
        var display = Self.load(DisplaySettings(), Self.displayKeys, from: settings)
        display.usagePriority = settings.value(forKey: Self.usagePriorityKey).flatMap(DisplaySettings.UsagePriority.init(rawValue:)) ?? display.usagePriority
        display.pillContent = settings.value(forKey: Self.pillContentKey).flatMap(DisplaySettings.PillContent.init(rawValue:)) ?? display.pillContent
        display.historyLength = settings.value(forKey: Self.historyLengthKey) ?? display.historyLength
        let controller = AgentsController(
            token: token,
            remoteToken: remoteToken,
            home: URL.homeDirectory,
            alerts: Self.load(AlertSettings(), Self.alertKeys, from: settings),
            display: display,
            showsUsage: settings.value(forKey: Self.usageKey) ?? false,
            storageDirectory: context.storageDirectory,
            t3Servers: (settings.value(forKey: Self.t3ServersKey) ?? []).compactMap(T3Server.init),
            logger: context.logger
        )
        controller.answersCodexPermissionsInTerminal = settings.value(forKey: Self.codexPermissionsInTerminalKey) ?? false
        self.controller = controller

        context.observe({ controller.remoteToken }) { settings.set($0, forKey: Self.remoteTokenKey) }
        context.observe({ controller.t3Connections.map(\.server.line) }) { settings.set($0, forKey: Self.t3ServersKey) }
        context.observe({ controller.showsUsage }) { settings.set($0, forKey: Self.usageKey) }
        context.observe({ controller.answersCodexPermissionsInTerminal }) { settings.set($0, forKey: Self.codexPermissionsInTerminalKey) }
        context.observe({ controller.alerts }) { Self.save($0, Self.alertKeys, to: settings) }
        context.observe({ controller.display }) { display in
            Self.save(display, Self.displayKeys, to: settings)
            settings.set(display.usagePriority.rawValue, forKey: Self.usagePriorityKey)
            settings.set(display.pillContent.rawValue, forKey: Self.pillContentKey)
            settings.set(display.historyLength, forKey: Self.historyLengthKey)
        }
        context.derive(\.pillStatus) { controller.store.pillStatus(for: controller.display) }
        context.derive(\.contentSize) {
            Self.contentSize(for: controller)
        }
        context.observe({ controller.store.sessions }) { [unowned context] _ in
            if let announcement = controller.sessionsDidChange() {
                context.announce(announcement)
            }
        }
        context.observe({ [unowned context] in context.isScreenVisible }) { isVisible in
            controller.screenVisibilityChanged(to: isVisible)
        }
    }

    public func activate() async throws {
        await controller.start()
    }

    public func deactivate() async {
        await controller.stop()
    }

    public func makeScreen() -> AnyView {
        AnyView(AgentsScreen(controller: controller))
    }

    public func makeNavigationAccessory() -> AnyView? {
        AnyView(UsageBar(controller: controller))
    }

    public func makeSettingsView() -> AnyView? {
        AnyView(AgentsSettings(controller: controller))
    }

    private static func storedToken(forKey key: String, in settings: PluginSettings) -> String {
        if let stored: String = settings.value(forKey: key) { return stored }
        let token = HookServer.makeToken()
        settings.set(token, forKey: key)
        return token
    }

    private static func load<Settings>(_ defaults: Settings, _ keys: [(key: String, value: WritableKeyPath<Settings, Bool>)], from settings: PluginSettings) -> Settings {
        keys.reduce(into: defaults) { loaded, entry in
            loaded[keyPath: entry.value] = settings.value(forKey: entry.key) ?? loaded[keyPath: entry.value]
        }
    }

    private static func save<Settings>(_ value: Settings, _ keys: [(key: String, value: WritableKeyPath<Settings, Bool>)], to settings: PluginSettings) {
        for entry in keys {
            settings.set(value[keyPath: entry.value], forKey: entry.key)
        }
    }
}
