import AppKit
import IsletTestSupport
import SwiftUI
import Testing
@testable import IsletHost

struct PluginCarouselTests {
    @Test func neighboursLineUpEdgeToEdgeOnBothSides() {
        #expect(PluginCarousel.offsets(for: [800, 300, 500], selectedIndex: 1) == [-550, 0, 400])
        #expect(PluginCarousel.offsets(for: [200, 400, 600], selectedIndex: 2) == [-800, -500, 0])
        #expect(PluginCarousel.offsets(for: [600, 400, 200], selectedIndex: 0) == [0, 500, 800])
    }

    @Test func aSinglePluginIsCentered() {
        #expect(PluginCarousel.offsets(for: [420], selectedIndex: 0) == [0])
    }

    @MainActor
    @Test func onlyTheSelectedPluginsScreenExists() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        var shown: Set<String> = []
        func screen(_ id: String) -> AnyView {
            AnyView(Text(id).onAppear { shown.insert(id) }.onDisappear { shown.remove(id) })
        }
        let first = try await harness.registerStub(in: registry) { $0.screen = screen("first") }
        try await harness.registerSecond(in: registry) { $0.screen = screen("second") }
        registry.select(first.context.manifest.id)

        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 600, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: PluginCarousel(registry: registry, geometry: .placeholder, animation: .linear(duration: 0.05)))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await waitUntil { shown == ["first"] }

        registry.select(secondManifest.id)
        try await waitUntil { shown == ["second"] }
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
