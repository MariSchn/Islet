import IsletCore
import SwiftUI

public struct NotchHostView: View {
    private let controller: NotchController
    private let registry: PluginRegistry
    private let openSettings: () -> Void

    public init(controller: NotchController, registry: PluginRegistry, openSettings: @escaping () -> Void) {
        self.controller = controller
        self.registry = registry
        self.openSettings = openSettings
    }

    public var body: some View {
        VStack(spacing: 0) {
            NotchNavigationBar(
                registry: registry,
                geometry: controller.geometry,
                sideWidth: controller.navigationSideWidth,
                animation: switchAnimation,
                openSettings: openSettings
            )
            .frame(height: controller.geometry.notchSize.height)
            PluginCarousel(registry: registry, geometry: controller.geometry, animation: switchAnimation)
        }
        .foregroundStyle(.white)
        .environment(\.notchAnimation, switchAnimation)
    }

    private var switchAnimation: Animation {
        controller.animation.animation(expanding: true)
    }
}

struct PluginCarousel: View {
    let registry: PluginRegistry
    let geometry: NotchGeometry
    let animation: Animation

    private struct Placement: Equatable {
        let id: String
        let size: CGSize
        let offset: CGFloat
    }

    private var placements: [Placement] {
        let entries = registry.enabledEntries
        guard let selectedIndex = entries.firstIndex(where: { $0.id == registry.selectedID }) else { return [] }
        let sizes = entries.map { geometry.contentSize(for: $0.context.contentSize) }
        let offsets = Self.offsets(for: sizes.map(\.width), selectedIndex: selectedIndex)
        return entries.indices.map { Placement(id: entries[$0].id, size: sizes[$0], offset: offsets[$0]) }
    }

    nonisolated static func offsets(for widths: [CGFloat], selectedIndex: Int) -> [CGFloat] {
        let centers = widths.indices.map { widths[..<$0].reduce(0, +) + widths[$0] / 2 }
        return centers.map { $0 - centers[selectedIndex] }
    }

    var body: some View {
        let placements = placements
        ZStack(alignment: .top) {
            if placements.isEmpty {
                Text("No plugins enabled")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ForEach(placements, id: \.id) { placement in
                let isSelected = placement.id == registry.selectedID
                ZStack {
                    // The transition keeps the last screen until it has moved out.
                    if isSelected, let entry = registry.entry(for: placement.id) {
                        let scale = geometry.contentScale
                        PluginScreen(entry: entry)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .padding(12)
                            .frame(width: placement.size.width / scale, height: placement.size.height / scale)
                            .scaleEffect(scale, anchor: .top)
                            .transition(.opacity)
                    }
                }
                .frame(width: placement.size.width, height: placement.size.height, alignment: .top)
                // Lets the screens move along although they only appear and disappear during the animation.
                .geometryGroup()
                .allowsHitTesting(isSelected)
                .accessibilityHidden(!isSelected)
                .offset(x: placement.offset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(animation, value: placements)
    }
}

private struct PluginScreen: View {
    let entry: PluginEntry

    var body: some View {
        switch entry.state {
        case .active:
            entry.screen
        case .failed(let error):
            Label("\(entry.manifest.displayName) failed to start: \(error.localizedDescription)", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        case .inactive, .activating, .deactivating:
            ProgressView()
                .controlSize(.small)
        }
    }
}

struct NotchNavigationBar: View {
    let registry: PluginRegistry
    let geometry: NotchGeometry
    let sideWidth: CGFloat
    let animation: Animation
    let openSettings: () -> Void

    private static let trailingPadding: CGFloat = 8

    var body: some View {
        HStack(spacing: 0) {
            PluginTabCarousel(registry: registry, width: sideWidth, animation: animation)
                .frame(width: sideWidth)
            Color.clear
                .frame(width: geometry.notchSize.width)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                accessory
                    .frame(minWidth: 0, maxWidth: 0, maxHeight: .infinity, alignment: .trailing)
                    // Lets it move along with the settings button although it only appears and disappears during the animation.
                    .geometryGroup()
                NotchBarButton(title: "Islet Settings", systemImage: "gearshape", isSelected: false, action: openSettings)
            }
            .padding(.trailing, Self.trailingPadding)
            .frame(width: sideWidth)
        }
    }

    private var accessory: some View {
        ZStack {
            if let entry = registry.selectedID.flatMap(registry.entry(for:)), entry.state.isActive, let accessory = entry.navigationAccessory {
                accessory
                    // The room at its own plugin's width, so that its layout stays while it fades out.
                    .frame(width: Self.accessoryWidth(for: entry.context.contentSize, in: geometry), alignment: .trailing)
                    .id(entry.id)
                    .transition(.opacity)
            }
        }
        .animation(animation, value: registry.selectedID)
    }

    static func accessoryWidth(for contentSize: CGSize?, in geometry: NotchGeometry) -> CGFloat {
        geometry.navigationSideWidth(for: contentSize) - trailingPadding - NotchBarButton.width
    }
}

private struct PluginTabCarousel: View {
    let registry: PluginRegistry
    let width: CGFloat
    let animation: Animation

    private static let step: CGFloat = 34
    private static let fadeWidth: CGFloat = 16
    private static let selectedInset: CGFloat = NotchGeometry.navigationSideMinWidth / 2

    var body: some View {
        let entries = registry.enabledEntries
        let selectedIndex = entries.firstIndex { $0.id == registry.selectedID }
        ZStack {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                let distance = index - (selectedIndex ?? 0)
                let offset = width / 2 - Self.selectedInset + CGFloat(distance) * Self.step
                NotchBarButton(title: entry.manifest.displayName, systemImage: entry.manifest.systemImage, isSelected: index == selectedIndex) {
                    registry.select(entry.id)
                }
                .opacity(index == selectedIndex ? 1 : 0.45)
                .offset(x: offset)
                .allowsHitTesting(abs(offset) <= width / 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .mask(
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: Self.fadeWidth)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: Self.fadeWidth)
            }
        )
        .animation(animation, value: selectedIndex)
    }
}

private struct NotchBarButton: View {
    static let width: CGFloat = 30

    let title: String
    let systemImage: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .frame(width: Self.width, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(isSelected ? .white.opacity(0.18) : .clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
