import AppKit
import IsletCore
import QuickLook
import SwiftUI

struct ShelfScreen: View {
    let store: ShelfStore
    var sendByAirDrop: @MainActor ([URL]) -> Void = AirDrop.send
    @State private var isTargeted = false
    @State private var selection = ShelfSelection()
    @State private var quickLookURL: URL?
    @State private var quickLookItems: [URL] = []
    @FocusState private var isFocused: Bool
    @Environment(\.notchAnimation) private var animation

    var body: some View {
        HStack(spacing: ShelfPlugin.cardSpacing) {
            shelf
            if store.showsAirDrop {
                AirDropCard(selection: selectedItems.map(\.url), send: sendByAirDrop)
                    .frame(width: ShelfPlugin.airDropWidth)
            }
        }
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(.space) {
            let items = selectedItems
            guard !items.isEmpty else { return .ignored }
            showQuickLook(items)
            return .handled
        }
        .onAppear { store.refreshReachability() }
        .onChange(of: store.items.map { $0.id }) { _, order in
            let present = Set(order)
            var removed = Array(selection.ids.subtracting(present))
            if let anchor = selection.anchor, !present.contains(anchor) {
                removed.append(anchor)
            }
            selection.remove(removed)
            let urls = Set(store.items.map(\.url))
            quickLookItems.removeAll { !urls.contains($0) }
            if let quickLookURL, !urls.contains(quickLookURL) {
                self.quickLookURL = quickLookItems.first
            }
        }
        .quickLookPreview($quickLookURL, in: quickLookItems)
    }

    private var shelf: some View {
        ZStack {
            if store.items.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 4)
                    Text("Drop something here")
                        .font(.system(size: 13, weight: .medium))
                    Text("Files, links, images or text")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            } else {
                GeometryReader { geometry in
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: ShelfPlugin.itemSpacing) {
                            ForEach(store.items) { item in
                                ShelfItemView(
                                    item: item,
                                    isSelected: selection.contains(item.id),
                                    onSelect: { select(item.id) },
                                    onRemove: { store.remove(item.id) },
                                    targets: actionTargets(for: item),
                                    onOpen: open,
                                    onQuickLook: showQuickLook,
                                    onShowInFinder: showInFinder,
                                    onRemoveTargets: remove
                                )
                            }
                        }
                        .padding(ShelfPlugin.listPadding)
                        .frame(minWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .topLeading)
                        .background {
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture { selection.clear() }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white.opacity(isTargeted ? 0.1 : 0))
        .card()
        .overlay {
            if store.items.isEmpty || isTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white.opacity(isTargeted ? 0.6 : 0.15), style: StrokeStyle(lineWidth: 1.5, dash: isTargeted ? [] : [6]))
            }
        }
        .animation(.snappy(duration: 0.2), value: isTargeted)
        .animation(animation, value: store.items.map(\.id))
        .onDrop(of: ShelfPlugin.acceptedTypes, isTargeted: $isTargeted) { providers in
            Task { @MainActor in
                await addToShelf(providers)
            }
            return true
        }
        .contextMenu {
            Menu("Clear Shelf") {
                Button("Remove All \(store.items.count) Items", role: .destructive) { store.removeAll() }
            }
            .disabled(store.items.isEmpty)
        }
    }

    private var selectedItems: [ShelfItem] {
        store.items.filter { selection.contains($0.id) }
    }

    private func select(_ id: ShelfItem.ID) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            selection.commandClick(id)
        } else if flags.contains(.shift) {
            selection.shiftClick(id, displayOrder: store.items.map(\.id))
        } else {
            selection.click(id)
        }
        isFocused = true
    }

    private func actionTargets(for item: ShelfItem) -> [ShelfItem] {
        if selection.contains(item.id) {
            selectedItems
        } else {
            [item]
        }
    }

    private func open(_ items: [ShelfItem]) {
        for item in items {
            NSWorkspace.shared.open(item.url)
        }
    }

    private func showQuickLook(_ items: [ShelfItem]) {
        let urls = items.map(\.url)
        guard let first = urls.first else { return }
        quickLookItems = urls
        quickLookURL = first
    }

    private func showInFinder(_ items: [ShelfItem]) {
        NSWorkspace.shared.activateFileViewerSelecting(items.map(\.url))
    }

    private func remove(_ items: [ShelfItem]) {
        for item in items {
            store.remove(item.id)
        }
    }

    private func addToShelf(_ providers: [NSItemProvider]) async {
        var files: [URL] = []
        for item in await DroppedItem.load(from: providers) {
            switch item {
            case .file(let url): files.append(url)
            case .link(let url): store.addLink(url)
            case .image(let data, let fileExtension): store.addImage(data: data, fileExtension: fileExtension)
            case .text(let text): store.addText(text)
            }
        }
        await store.add(files)
    }
}

/// Sends what is dropped on it, or the selected items on a click.
private struct AirDropCard: View {
    let selection: [URL]
    let send: @MainActor ([URL]) -> Void
    @State private var isTargeted = false

    var body: some View {
        Button {
            guard !selection.isEmpty else { return }
            send(selection)
        } label: {
            VStack(spacing: 6) {
                if let icon = AirDrop.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 44, height: 44)
                        .scaleEffect(isTargeted ? 1.12 : 1)
                }
                VStack(spacing: 1) {
                    Text("AirDrop")
                        .font(.system(size: 12, weight: .semibold))
                    Text(caption)
                        .font(.system(size: 10))
                        .foregroundStyle(selection.isEmpty && !isTargeted ? .secondary : .primary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.blue.opacity(isTargeted ? 0.35 : 0))
            .card()
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.2), value: isTargeted)
        .onDrop(of: [.fileURL, .url, .image], isTargeted: $isTargeted) { providers in
            Task { @MainActor in
                let items = await DroppedItem.load(from: providers).compactMap { try? $0.sendableURL() }
                send(items)
            }
            return true
        }
    }

    private var caption: String {
        if isTargeted || selection.isEmpty {
            "Drop to send"
        } else if selection.count == 1 {
            "Send 1 item"
        } else {
            "Send \(selection.count) items"
        }
    }
}

private struct ShelfItemView: View {
    let item: ShelfItem
    let isSelected: Bool
    let onSelect: () -> Void
    let onRemove: () -> Void
    let targets: [ShelfItem]
    let onOpen: ([ShelfItem]) -> Void
    let onQuickLook: ([ShelfItem]) -> Void
    let onShowInFinder: ([ShelfItem]) -> Void
    let onRemoveTargets: ([ShelfItem]) -> Void
    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 3) {
            FileThumbnail(url: item.url, size: 52)
                .padding(4)
                .background(.white.opacity(isSelected ? 0.18 : isHovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if isHovering {
                        Button(action: onRemove) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(.white, .black.opacity(0.6))
                        }
                        .buttonStyle(.plain)
                        .offset(x: 5, y: -3)
                        .accessibilityLabel("Remove from Shelf")
                    }
                }
            Text(item.label)
                .font(.system(size: 10.5))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .frame(width: ShelfPlugin.itemWidth, height: ShelfPlugin.itemHeight, alignment: .top)
        .contentShape(Rectangle())
        .opacity(item.isReachable ? 1 : 0.4)
        .onHover { isHovering = $0 }
        .onTapGesture { onSelect() }
        .onDrag {
            isHovering = false
            return NSItemProvider(object: item.url as NSURL)
        }
        .contextMenu {
            Button("Open") { onOpen(targets) }
            Button("Quick Look") { onQuickLook(targets) }
            Button("Show in Finder") { onShowInFinder(targets) }
            ShareLink(items: targets.map(\.url))
            Divider()
            Button("Remove from Shelf", role: .destructive) { onRemoveTargets(targets) }
        }
        .help(item.url.path)
    }
}
