import AppKit
import SwiftUI
import Testing
import IsletCore
@testable import IsletHost
import IsletTestSupport

@MainActor
struct NotchViewTests {
    @Test func firstClickReachesTheNotchWhileItsWindowIsNotKey() throws {
        let controller = NotchController(settings: AppSettings())
        let size = controller.geometry.panelSize
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: size.width, height: size.height), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: NotchView(controller: controller) { EmptyView() })
        window.contentView = view
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        view.layoutSubtreeIfNeeded()
        let click = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: CGPoint(x: size.width / 2, y: size.height - 4), modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))

        #expect(!window.isKeyWindow)
        #expect(view.acceptsFirstMouse(for: click))
    }

    @Test(arguments: ["exclamationmark.circle.fill", "arrow.triangle.pull", "gauge.with.dots.needle.67percent", nil])
    func anAnnouncementFitsIntoItsShape(symbol: String?) {
        let geometry = NotchGeometry.placeholder
        let announcement = PillAnnouncement(text: "Flaky retry test · Wants to run the retry test", systemImage: symbol)
        let width = geometry.announcementShapeSize(for: announcement, pill: nil).width
        #expect(width > geometry.notchSize.width)
        #expect(NSHostingView(rootView: AnnouncementView(announcement: announcement).fixedSize()).fittingSize.width <= width)
    }

    @Test func aClickOnAnAnnouncementOpensTheNotch() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let controller = NotchController(settings: AppSettings())
        controller.attach(registry)
        let stub = try await harness.registerStub(in: registry)
        let size = controller.geometry.panelSize
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: size.width, height: size.height), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: NotchView(controller: controller) { EmptyView() })
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        stub.context.announce(PillAnnouncement(text: "Agent finished"))

        let deadline = ContinuousClock.now + .seconds(5)
        while !controller.isExpanded {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(20))
            let announcement = CGPoint(x: size.width / 2, y: size.height - controller.geometry.notchSize.height - NotchGeometry.announcementHeight / 2)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] where controller.announcement != nil {
                window.sendEvent(try #require(NSEvent.mouseEvent(
                    with: type, location: announcement, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                )))
            }
        }
    }
}
