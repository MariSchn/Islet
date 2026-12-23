import Carbon.HIToolbox
import Testing
@testable import IsletHost

@MainActor
struct GlobalHotKeyTests {
    @Test func pressingTheShortcutIsReported() throws {
        var presses = 0
        let hotKey = GlobalHotKey { presses += 1 }
        hotKey.register(.controlOptionI)
        hotKey.register(.off)

        try press(signature: 0x4953_4C54)
        #expect(presses == 1)
        try press(signature: 0x4F54_4852)
        #expect(presses == 1)
    }

    /// Sends the event to this process only, not to the whole system.
    private func press(signature: OSType) throws {
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, EventAttributes(kEventAttributeNone), &event)
        let pressed = try #require(event)
        var id = EventHotKeyID(signature: signature, id: 1)
        SetEventParameter(pressed, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
        SendEventToEventTarget(pressed, GetApplicationEventTarget())
    }
}
