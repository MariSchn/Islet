import AppKit
import IsletCore
import IsletTestSupport
import SwiftUI
import Testing
@testable import IsletHost

@MainActor
struct SettingsViewTests {
    @Test func openingTheWindowAgainRefreshesThePage() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        var appearances = 0
        try await harness.registerStub(in: registry) {
            $0.settingsView = AnyView(Section { Text("Settings") }.onAppear { appearances += 1 })
        }
        let navigation = SettingsNavigation()
        navigation.pane = .plugin(StubPlugin.manifest.id)
        let view = SettingsView(settings: AppSettings(), registry: registry, navigation: navigation, info: AppInfo(sourceURL: URL(filePath: "/")), updater: nil)
        let window = NSPanel(contentRect: CGRect(x: -10_000, y: -10_000, width: 820, height: 600), styleMask: .nonactivatingPanel, backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await waitUntil { appearances == 1 }

        window.orderOut(nil)
        navigation.openings += 1
        window.orderFrontRegardless()
        try await waitUntil { appearances == 2 }
    }

    @Test func resettingAlsoTurnsTheUpdateCheckOn() {
        let settings = AppSettings()
        settings.showsMenuBarIcon = false
        let updater = StubUpdater()
        GeneralSettings(settings: settings, loginItem: LoginItem(), updater: updater).reset()
        #expect(settings.showsMenuBarIcon)
        #expect(updater.automaticallyChecksForUpdates)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

private final class StubUpdater: AppUpdater {
    let canCheckForUpdates = true
    var automaticallyChecksForUpdates = false

    func checkForUpdates() {}
}
