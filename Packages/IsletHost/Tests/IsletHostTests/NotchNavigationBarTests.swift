import AppKit
import IsletTestSupport
import SwiftUI
import Testing
@testable import IsletHost

@MainActor
struct NotchNavigationBarTests {
    @Test func onlyTheSelectedPluginsAccessoryIsShown() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        var shown: [String: CGFloat] = [:]
        func accessory(_ id: String) -> AnyView {
            AnyView(GeometryReader { proxy in
                Color.clear.onAppear { shown[id] = proxy.size.width }.onDisappear { shown[id] = nil }
            })
        }
        let first = try await harness.registerStub(in: registry) { $0.navigationAccessory = accessory("first") }
        let second = try await harness.registerSecond(in: registry) { $0.navigationAccessory = accessory("second") }
        first.context.contentSize = CGSize(width: 520, height: 200)
        second.context.contentSize = CGSize(width: 400, height: 200)
        registry.select(first.context.manifest.id)

        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 600, height: 40), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: NotchNavigationBar(registry: registry, geometry: .placeholder, sideWidth: 160, animation: .linear(duration: 0.05)) {})
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await waitUntil { shown == ["first": 122] }

        registry.select(secondManifest.id)
        try await waitUntil { shown == ["second": 62] }

        await registry.setEnabled(false, for: secondManifest.id)
        try await waitUntil { shown == ["first": 122] }
    }
}
