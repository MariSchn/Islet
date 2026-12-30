import CoreGraphics
import Foundation
import IsletCore
import IsletTestSupport
import Testing
@testable import TimerPlugin

@MainActor
struct TimerSizingTests {
    @Test func timersHeightGrowsWithTimersUpToFourRows() {
        let base: CGFloat = 2 * 12 + 28 + 12 + 44
        #expect(TimerPlugin.contentSize(mode: .timers, timerCount: 0) == CGSize(width: 400, height: base))
        #expect(TimerPlugin.contentSize(mode: .timers, timerCount: 1) == CGSize(width: 400, height: base + 12 + 54))
        #expect(TimerPlugin.contentSize(mode: .timers, timerCount: 4) == CGSize(width: 400, height: base + 12 + 4 * 54))
        #expect(TimerPlugin.contentSize(mode: .timers, timerCount: 5) == TimerPlugin.contentSize(mode: .timers, timerCount: 4))
        #expect(TimerPlugin.contentSize(mode: .timers, timerCount: 40) == TimerPlugin.contentSize(mode: .timers, timerCount: 4))
    }

    @Test func pomodoroAndStopwatchIgnoreTheTimerCount() {
        let size = CGSize(width: 400, height: 2 * 12 + 28 + 12 + 128)
        for mode in [TimerMode.pomodoro, .stopwatch] {
            #expect(TimerPlugin.contentSize(mode: mode, timerCount: 0) == size)
            #expect(TimerPlugin.contentSize(mode: mode, timerCount: 3) == size)
        }
    }

    @Test func theScreenFillsTheSize() {
        let store = TimerStore(directory: .temporaryDirectory.appending(path: UUID().uuidString))
        for mode in TimerMode.allCases {
            store.mode = mode
            #expect(abs(unusedHeight(of: TimerPlugin.contentSize(mode: mode, timerCount: 0), showing: TimerScreen(store: store))) <= 1)
        }
        store.mode = .timers
        for count in 1...4 {
            store.startTimer(minutes: count)
            #expect(abs(unusedHeight(of: TimerPlugin.contentSize(mode: .timers, timerCount: count), showing: TimerScreen(store: store))) <= 1)
        }
    }

    @Test func contentSizeFollowsTheModeAndTimers() async throws {
        let suite = "TimerSizingTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: FileManager.default.temporaryDirectory.appending(path: "\(suite)/defaults").path))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { try? FileManager.default.removeItem(at: root) }
        let registry = PluginRegistry(storageRoot: root, userDefaults: defaults)
        let entry = try await registry.register(TimerPlugin.self)
        let plugin = try #require(entry.plugin as? TimerPlugin)
        let deadline = ContinuousClock.now + .seconds(2)
        while entry.context.contentSize != TimerPlugin.contentSize(mode: .timers, timerCount: 0) {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }

        plugin.store.startTimer(minutes: 5)
        plugin.store.startTimer(minutes: 10)
        while entry.context.contentSize != TimerPlugin.contentSize(mode: .timers, timerCount: 2) {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        plugin.store.mode = .pomodoro
        while entry.context.contentSize != TimerPlugin.contentSize(mode: .pomodoro, timerCount: 2) {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        await registry.setEnabled(false, for: TimerPlugin.manifest.id)
    }
}
