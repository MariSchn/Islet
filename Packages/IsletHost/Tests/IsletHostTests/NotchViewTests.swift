import AppKit
import SwiftUI
import Testing
import IsletCore
import IsletHost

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
}
