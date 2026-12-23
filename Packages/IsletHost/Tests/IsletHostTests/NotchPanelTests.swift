import AppKit
import IsletCore
import IsletTestSupport
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import IsletHost

/// The panel never becomes key, so the tests don't take the keyboard focus from the user.
@Suite(.serialized)
@MainActor
struct NotchPanelTests {
    private func makePanel(settings: AppSettings = AppSettings(), geometry: NotchGeometry = .placeholder, content: @escaping () -> some View = { EmptyView() }) -> NotchPanel {
        let controller = NotchController(settings: settings, geometry: geometry)
        controller.animation.collapseDelay = .milliseconds(20)
        let display = NotchDisplay(id: "test", persistentID: "test", name: "Test", isBuiltIn: false, hasHardwareNotch: false, isPrimary: false)
        return NotchPanel(display: display, controller: controller, content: content)
    }

    @Test func onlyTheOpenNotchTakesKeyFocus() {
        let panel = makePanel()
        #expect(!panel.canBecomeKey)
        panel.controller.expand()
        #expect(panel.canBecomeKey)
        panel.controller.collapse()
        #expect(!panel.canBecomeKey)
    }

    @Test func aDragThatEndsOutsideTheClosedNotchDoesNotOpenIt() async throws {
        let pointer = NSEvent.mouseLocation
        let belowTheClosedNotch = NotchGeometry(
            screenFrame: CGRect(x: pointer.x - 756, y: pointer.y + 100 - 982, width: 1512, height: 982),
            notchSize: CGSize(width: 196, height: 32),
            hasHardwareNotch: true
        )
        let panel = makePanel(geometry: belowTheClosedNotch)
        panel.controller.attach(Harness().makeRegistry())
        let drag = StubDrag()
        drag.draggingPasteboard.setString("file:///tmp/file", forType: .fileURL)
        defer { drag.draggingPasteboard.releaseGlobally() }

        #expect(panel.contentView?.draggingEntered(drag) == [])
        panel.contentView?.draggingExited(drag)
        panel.contentView?.draggingEnded(drag)
        #expect(!panel.controller.isHovering)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!panel.controller.isExpanded)
    }
}

@MainActor
private final class StubDrag: NSObject, @MainActor NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    let draggingDestinationWindow: NSWindow? = nil
    let draggingSourceOperationMask = NSDragOperation.copy
    let draggingLocation = NSPoint.zero
    let draggedImageLocation = NSPoint.zero
    let draggedImage: NSImage? = nil
    let draggingSource: Any? = nil
    let draggingSequenceNumber = 1
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    let springLoadingHighlight = NSSpringLoadingHighlight.none

    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
