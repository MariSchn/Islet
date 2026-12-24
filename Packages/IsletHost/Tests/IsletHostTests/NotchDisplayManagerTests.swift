import AppKit
import IsletTestSupport
import SwiftUI
import Testing
@testable import IsletHost

@Suite(.serialized)
@MainActor
struct NotchDisplayManagerTests {
    private let settings = AppSettings()
    /// None of the screens match the displays, so the panels stay outside all of them.
    private let geometry = NotchGeometry(screenFrame: CGRect(x: -10_000, y: -10_000, width: 1512, height: 982), notchSize: CGSize(width: 196, height: 32), hasHardwareNotch: true)

    private func display(_ id: String, isBuiltIn: Bool = false) -> NotchDisplay {
        NotchDisplay(id: id, persistentID: id, name: id, isBuiltIn: isBuiltIn, hasHardwareNotch: isBuiltIn, isPrimary: isBuiltIn)
    }

    private func makePanel(for display: NotchDisplay) -> NotchPanel {
        NotchPanel(display: display, controller: NotchController(settings: settings, geometry: geometry)) { EmptyView() }
    }

    @Test func notchesFollowTheConnectedDisplays() async throws {
        settings.displayPlacement = .all
        var connected = [display("Built-in", isBuiltIn: true)]
        let manager = NotchDisplayManager(settings: settings, connected: { connected }, makePanel: makePanel)
        defer {
            connected = []
            manager.relayout()
        }
        manager.start()
        let builtIn = try #require(manager.controllers.first)

        connected.append(display("Studio Display"))
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        try await waitUntil { manager.controllers.count == 2 }
        #expect(manager.controllers.first === builtIn)
        let external = try #require(manager.controllers.last)

        settings.displayPlacement = .display(id: "Studio Display", name: "Studio Display")
        try await waitUntil { manager.controllers.count == 1 }
        #expect(manager.controllers.first === external)

        connected.removeLast()
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        try await waitUntil { manager.controllers.first !== external }
        #expect(manager.controllers.count == 1)
    }
}
