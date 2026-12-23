import AppKit
import IsletCore
import SwiftUI

public enum SettingsPane: Hashable, Sendable {
    case general
    case notch
    case plugins
    case plugin(String)
    case about
}

@MainActor
@Observable
public final class SettingsNavigation {
    public var pane: SettingsPane? = .general
    /// The page is built anew for each opening of the window, so it shows the current state.
    var openings = 0

    public init() {}
}

public struct SettingsView: View {
    private let settings: AppSettings
    private let registry: PluginRegistry
    private let info: AppInfo
    private let updater: (any AppUpdater)?
    @Bindable private var navigation: SettingsNavigation
    @State private var loginItem = LoginItem()

    public init(settings: AppSettings, registry: PluginRegistry, navigation: SettingsNavigation, info: AppInfo, updater: (any AppUpdater)?) {
        self.settings = settings
        self.registry = registry
        self.navigation = navigation
        self.info = info
        self.updater = updater
    }

    public var body: some View {
        NavigationSplitView {
            List(selection: $navigation.pane) {
                Section {
                    SidebarRow("General", systemImage: "gearshape.fill", tint: .gray).tag(SettingsPane.general)
                    SidebarRow("Notch", systemImage: "macbook", tint: .blue).tag(SettingsPane.notch)
                    SidebarRow("Plugins", systemImage: "puzzlepiece.extension.fill", tint: .indigo).tag(SettingsPane.plugins)
                }
                Section {
                    ForEach(registry.orderedEntries) { entry in
                        SidebarRow(entry.manifest.displayName, systemImage: entry.manifest.systemImage, tint: entry.manifest.settingsTint, isOff: !registry.isEnabled(entry.id))
                            .tag(SettingsPane.plugin(entry.id))
                    }
                }
                Section {
                    Label {
                        Text("About \(info.name)")
                    } icon: {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .frame(width: 22, height: 22)
                    }
                    .tag(SettingsPane.about)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 215, max: 260)
        } detail: {
            detail
                .id(navigation.pane)
                .id(navigation.openings)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar(removing: .sidebarToggle)
        .frame(minWidth: 720, minHeight: 500)
    }

    @ViewBuilder private var detail: some View {
        switch navigation.pane ?? .general {
        case .general:
            SettingsPage("General", systemImage: "gearshape.fill", tint: .gray, summary: "Startup, the menu bar icon and updates.") {
                GeneralSettings(settings: settings, loginItem: loginItem, updater: updater)
            }
        case .notch:
            SettingsPage("Notch", systemImage: "macbook", tint: .blue, summary: "How the notch looks, opens and moves, and where it appears.") {
                NotchSettings(settings: settings)
                AnimationSettings(settings: settings)
            }
        case .plugins:
            SettingsPage("Plugins", systemImage: "puzzlepiece.extension.fill", tint: .indigo, summary: "Every screen in the notch is a plugin. Turn them on or off and choose their order.") {
                PluginList(registry: registry, navigation: navigation)
            }
        case .plugin(let id):
            if let entry = registry.entry(for: id) {
                PluginPage(entry: entry, registry: registry)
            }
        case .about:
            AboutPage(info: info, updater: updater)
        }
    }
}

extension PluginManifest {
    var settingsTint: Color {
        tint ?? .gray
    }
}

private struct SidebarRow: View {
    let title: String
    let systemImage: String
    let tint: Color
    let isOff: Bool

    init(_ title: String, systemImage: String, tint: Color, isOff: Bool = false) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.isOff = isOff
    }

    var body: some View {
        Label {
            HStack {
                Text(title)
                Spacer(minLength: 4)
                if isOff {
                    Text("Off")
                        .foregroundStyle(.tertiary)
                }
            }
        } icon: {
            SettingsIcon(systemImage: systemImage, tint: tint, size: 22)
        }
        .accessibilityValue(isOff ? "Off" : "")
    }
}
