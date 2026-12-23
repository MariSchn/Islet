import AppKit
import Carbon.HIToolbox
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

    @Test func arrowKeysAndEscapeControlTheNotchWhileTabMovesTheFocus() async throws {
        let harness = Harness()
        let registry = harness.makeRegistry()
        let panel = makePanel { VStack { TextField("First", text: .constant("")); TextField("Second", text: .constant("")) } }
        panel.controller.attach(registry)
        try await harness.registerStub(in: registry)
        try await harness.registerSecond(in: registry)
        showOffScreen(panel)
        defer { panel.orderOut(nil) }
        panel.controller.expandPinned()

        press(kVK_RightArrow, in: panel)
        #expect(registry.selectedID == secondManifest.id)
        press(kVK_LeftArrow, in: panel)
        #expect(registry.selectedID == StubPlugin.manifest.id)

        for modifiers in [[], .shift] as [NSEvent.ModifierFlags] {
            try await waitUntil {
                press(kVK_Tab, modifiers, in: panel)
                return panel.firstResponder is NSTextView
            }
            panel.makeFirstResponder(nil)
        }
        press(kVK_Escape, in: panel)
        #expect(!panel.controller.isExpanded)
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

    private func showOffScreen(_ panel: NotchPanel) {
        panel.setFrameOrigin(CGPoint(x: -10_000, y: -10_000))
        panel.orderFrontRegardless()
    }

    private func press(_ keyCode: Int, _ modifiers: NSEvent.ModifierFlags = [], in panel: NotchPanel) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: UInt16(keyCode))
        panel.keyDown(with: event!)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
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
