import CoreGraphics
import Foundation
import IsletCore
import Testing
@testable import ShelfPlugin

@MainActor
struct ShelfSizingTests {
    private let padding: CGFloat = 2 * 12 + 2 * 8
    private let fourItems: CGFloat = 4 * 84 + 3 * 6
    private let fiveItems: CGFloat = 5 * 84 + 4 * 6
    private let airDrop: CGFloat = 8 + 108

    @Test func widthGrowsWithItemsBetweenBounds() {
        let height = padding + 92
        #expect(ShelfPlugin.contentSize(forItemCount: 0, showsAirDrop: false) == CGSize(width: 360, height: height))
        #expect(ShelfPlugin.contentSize(forItemCount: 3, showsAirDrop: false) == CGSize(width: 360, height: height))
        #expect(ShelfPlugin.contentSize(forItemCount: 4, showsAirDrop: false) == CGSize(width: padding + fourItems, height: height))
        #expect(ShelfPlugin.contentSize(forItemCount: 5, showsAirDrop: false) == CGSize(width: padding + fiveItems, height: height))
        #expect(ShelfPlugin.contentSize(forItemCount: 6, showsAirDrop: false) == CGSize(width: 520, height: height))
        #expect(ShelfPlugin.contentSize(forItemCount: 50, showsAirDrop: false) == CGSize(width: 520, height: height))
    }

    @Test func airDropGetsItsOwnWidthBesideTheItems() {
        #expect(ShelfPlugin.contentSize(forItemCount: 0, showsAirDrop: true).width == 360)
        #expect(ShelfPlugin.contentSize(forItemCount: 5, showsAirDrop: true).width == padding + fiveItems + airDrop)
        #expect(ShelfPlugin.contentSize(forItemCount: 50, showsAirDrop: true).width == 520 + airDrop)
    }

    @Test func contentSizeFollowsTheItemsAndTheSavedAirDropSetting() async throws {
        let suite = "ShelfSizingTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: FileManager.default.temporaryDirectory.appending(path: "\(suite)/defaults").path))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { try? FileManager.default.removeItem(at: root) }
        let registry = PluginRegistry(storageRoot: root, userDefaults: defaults)
        let entry = try await registry.register(ShelfPlugin.self)
        let plugin = try #require(entry.plugin as? ShelfPlugin)
        let deadline = ContinuousClock.now + .seconds(2)
        while entry.context.contentSize != ShelfPlugin.contentSize(forItemCount: 0, showsAirDrop: true) {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }

        let files = try (0..<4).map { index in
            let file = root.appending(path: "\(index).txt")
            try Data("\(index)".utf8).write(to: file)
            return file
        }
        #expect(plugin.store.copyMode == .temporary)
        await plugin.store.add(files)
        while entry.context.contentSize != ShelfPlugin.contentSize(forItemCount: 4, showsAirDrop: true) {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }

        plugin.store.showsAirDrop = false
        while entry.context.contentSize != ShelfPlugin.contentSize(forItemCount: 4, showsAirDrop: false) {
            try #require(ContinuousClock.now < deadline)
            await Task.yield()
        }
        #expect(entry.context.settings.value(forKey: ShelfPlugin.showsAirDropKey) == false)
    }
}
