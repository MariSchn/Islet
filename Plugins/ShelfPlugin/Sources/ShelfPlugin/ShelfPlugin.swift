import IsletCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
public final class ShelfPlugin: IsletPlugin {
    public static let manifest = PluginManifest(id: "islet.shelf", displayName: "Shelf", systemImage: "tray.full", summary: "Park files, text, links and images, then drag them into any app.", tint: .teal)
    static let contentPadding: CGFloat = 12
    static let listPadding: CGFloat = 8
    static let itemWidth: CGFloat = 84
    static let itemHeight: CGFloat = 92
    static let itemSpacing: CGFloat = 6
    static let cardSpacing: CGFloat = 8
    static let airDropWidth: CGFloat = 108
    static let minContentWidth: CGFloat = 360
    static let maxContentWidth: CGFloat = 520

    static func contentSize(forItemCount count: Int, showsAirDrop: Bool) -> CGSize {
        let items = CGFloat(count) * itemWidth + CGFloat(max(count - 1, 0)) * itemSpacing
        let airDrop = showsAirDrop ? cardSpacing + airDropWidth : 0
        let width = 2 * contentPadding + 2 * listPadding + items + airDrop
        return CGSize(
            width: min(max(width, minContentWidth), maxContentWidth + airDrop),
            height: 2 * contentPadding + 2 * listPadding + itemHeight
        )
    }

    static let copyModeKey = "copyMode"
    static let showsAirDropKey = "showsAirDrop"
    static let showsCountPillKey = "showsCountPill"

    static func countPill(itemCount: Int, showsCount: Bool) -> PillStatus? {
        guard showsCount, itemCount > 0 else { return nil }
        return PillStatus(
            text: itemCount == 1 ? "1 item" : "\(itemCount) items",
            systemImage: "tray.full",
            priority: .ambient
        )
    }

    let store: ShelfStore

    public init(context: PluginContext) {
        let store = ShelfStore(directory: context.storageDirectory, logger: context.logger)
        store.copyMode = ShelfCopyMode(stored: context.settings.value(forKey: Self.copyModeKey))
        store.showsAirDrop = context.settings.value(forKey: Self.showsAirDropKey) ?? true
        store.showsCountPill = context.settings.value(forKey: Self.showsCountPillKey) ?? false
        self.store = store
        context.derive(\.contentSize) { [store] in Self.contentSize(forItemCount: store.items.count, showsAirDrop: store.showsAirDrop) }
        context.derive(\.pillStatus) { [store] in
            Self.countPill(itemCount: store.items.count, showsCount: store.showsCountPill)
        }
        context.observe({ [store] in store.copyMode }) { [settings = context.settings] mode in
            settings.set(mode.rawValue, forKey: Self.copyModeKey)
        }
        context.observe({ [store] in store.showsAirDrop }) { [settings = context.settings] shows in
            settings.set(shows, forKey: Self.showsAirDropKey)
        }
        context.observe({ [store] in store.showsCountPill }) { [settings = context.settings] shows in
            settings.set(shows, forKey: Self.showsCountPillKey)
        }
    }

    public func activate() async throws {
        store.load()
    }

    public func makeScreen() -> AnyView {
        AnyView(ShelfScreen(store: store))
    }

    public func makeSettingsView() -> AnyView? {
        AnyView(ShelfSettings(store: store))
    }

    public var acceptedDropTypes: [UTType] { Self.acceptedTypes }

    static let acceptedTypes: [UTType] = [.fileURL, .url, .image, .plainText]
}

private struct ShelfSettings: View {
    @Bindable var store: ShelfStore

    var body: some View {
        Section {
            Picker(selection: $store.copyMode) {
                ForEach(ShelfCopyMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            } label: {
                SettingLabel("Keep a copy of dropped files", info: "Without a copy, the shelf points to the original file, which can move or disappear. Copies are deleted when you remove the item.")
            }
            Toggle(isOn: $store.showsAirDrop) {
                SettingLabel("Show AirDrop next to the shelf", info: "Drop files, links or images on it to send them to a device nearby. A click on it sends the selected items.")
            }
            Toggle("Show the number of items in the collapsed notch", isOn: $store.showsCountPill)
        } header: {
            Text("Shelf")
        }
    }
}
