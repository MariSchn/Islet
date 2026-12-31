import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

public enum PluginState: Sendable {
    case inactive
    case activating
    case active
    case deactivating
    case failed(any Error)

    public var isActive: Bool {
        if case .active = self { return true }
        return false
    }
}

public enum NavigationDirection: Sendable, Equatable {
    case forward
    case backward
}

public enum PluginRegistryError: Error, Equatable {
    case duplicateID(String)
    case invalidID(String)
}

@MainActor
@Observable
public final class PluginEntry: @MainActor Identifiable {
    public let manifest: PluginManifest
    public let context: PluginContext
    public let plugin: any IsletPlugin
    public internal(set) var state: PluginState = .inactive

    @ObservationIgnored var pendingTransition: Task<Void, Never>?
    @ObservationIgnored private var cachedScreen: AnyView?
    @ObservationIgnored private var cachedNavigationAccessory: AnyView??
    @ObservationIgnored private var cachedSettingsView: AnyView??

    public var id: String { manifest.id }

    public var screen: AnyView {
        if let cachedScreen { return cachedScreen }
        let screen = plugin.makeScreen()
        cachedScreen = screen
        return screen
    }

    public var navigationAccessory: AnyView? {
        if let cachedNavigationAccessory { return cachedNavigationAccessory }
        let view = plugin.makeNavigationAccessory()
        cachedNavigationAccessory = .some(view)
        return view
    }

    public var settingsView: AnyView? {
        if let cachedSettingsView { return cachedSettingsView }
        let view = plugin.makeSettingsView()
        cachedSettingsView = .some(view)
        return view
    }

    init(manifest: PluginManifest, context: PluginContext, plugin: any IsletPlugin) {
        self.manifest = manifest
        self.context = context
        self.plugin = plugin
    }
}

@MainActor
@Observable
public final class PluginRegistry {
    public private(set) var entries: [PluginEntry] = []
    public private(set) var selectedID: String?

    private var disabledIDs: Set<String>
    private var enabledIDs: Set<String>
    private var order: [String]
    private var preferredID: String?
    private var expandedNotches: Set<ObjectIdentifier> = []
    private let storageRoot: URL
    private let userDefaults: UserDefaults
    private let disabledKey = "islet.disabledPlugins"
    private let enabledKey = "islet.enabledPlugins"
    private let selectedKey = "islet.selectedPlugin"
    private let orderKey = "islet.pluginOrder"

    public init(storageRoot: URL, userDefaults: UserDefaults = .standard) {
        self.storageRoot = storageRoot
        self.userDefaults = userDefaults
        self.disabledIDs = Set(userDefaults.stringArray(forKey: disabledKey) ?? [])
        self.enabledIDs = Set(userDefaults.stringArray(forKey: enabledKey) ?? [])
        self.preferredID = userDefaults.string(forKey: selectedKey)
        self.order = userDefaults.stringArray(forKey: orderKey) ?? []
    }

    public var orderedEntries: [PluginEntry] {
        var remaining = entries
        var ordered: [PluginEntry] = []
        for id in order {
            if let index = remaining.firstIndex(where: { $0.id == id }) {
                ordered.append(remaining.remove(at: index))
            }
        }
        return ordered + remaining
    }

    public var enabledEntries: [PluginEntry] {
        orderedEntries.filter { isEnabled($0.id) }
    }

    private var activeEntries: [PluginEntry] {
        enabledEntries.filter(\.state.isActive)
    }

    public func move(_ id: String, by offset: Int) {
        var ids = orderedEntries.map(\.id)
        guard let index = ids.firstIndex(of: id) else { return }
        let target = min(max(index + offset, 0), ids.count - 1)
        guard target != index else { return }
        ids.insert(ids.remove(at: index), at: target)
        order = ids
        userDefaults.set(ids, forKey: orderKey)
    }

    public func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        var ids = orderedEntries.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        order = ids
        userDefaults.set(ids, forKey: orderKey)
    }

    public func activePill(_ selection: PillSelection, keeping heldID: String? = nil) -> PillStatus? {
        pillOwner(selection, keeping: heldID).flatMap { entry(for: $0)?.context.pillStatus }
    }

    public func pillOwner(_ selection: PillSelection, keeping heldID: String? = nil) -> String? {
        if let urgent = Self.mostImportant(of: pillCandidates), urgent.pill.priority >= .attention {
            return urgent.id
        }
        return pillHolder(selection, keeping: heldID)
    }

    public func pillHolder(_ selection: PillSelection, keeping heldID: String? = nil) -> String? {
        let candidates = pillCandidates
        let mostImportant = Self.mostImportant(of: candidates)
        switch selection {
        case .mostImportant:
            return mostImportant?.id
        case .lastViewed:
            let held = candidates.first { $0.id == heldID } ?? candidates.first { $0.id == selectedID }
            return (held ?? mostImportant)?.id
        case .latestActivity:
            return candidates.max { $0.activity < $1.activity }?.id
        }
    }

    public func secondaryPillOwners(_ selection: PillSelection, keeping heldID: String? = nil) -> [String] {
        let owner = pillOwner(selection, keeping: heldID)
        return pillCandidates
            .filter { $0.id != owner }
            .sorted { ($0.pill.priority, $0.activity) > ($1.pill.priority, $1.activity) }
            .map(\.id)
    }

    private typealias PillCandidate = (id: String, pill: PillStatus, activity: Int)

    private var pillCandidates: [PillCandidate] {
        activeEntries.compactMap { entry in
            entry.context.pillStatus.map { (id: entry.id, pill: $0, activity: entry.context.pillActivity) }
        }
    }

    private static func mostImportant(of candidates: [PillCandidate]) -> PillCandidate? {
        candidates.max { ($0.pill.priority, $0.activity) < ($1.pill.priority, $1.activity) }
    }

    public var announcements: [PillAnnouncement] {
        activeEntries.compactMap(\.context.announcement)
    }

    public func announcer(of announcement: PillAnnouncement) -> String? {
        enabledEntries.first { $0.context.announcement?.id == announcement.id }?.id
    }

    public var selectedContentSize: CGSize? {
        enabledEntries.first { $0.id == selectedID }?.context.contentSize
    }

    public func dropTarget(for draggedTypes: [UTType]) -> PluginEntry? {
        let accepting = activeEntries.filter { entry in
            entry.plugin.acceptedDropTypes.contains { accepted in
                draggedTypes.contains { $0.conforms(to: accepted) }
            }
        }
        return accepting.first { $0.id == selectedID } ?? accepting.first
    }

    public func entry(for id: String) -> PluginEntry? {
        entries.first { $0.id == id }
    }

    /// The user's choice, or else the plugin's default.
    public func isEnabled(_ id: String) -> Bool {
        if disabledIDs.contains(id) { return false }
        return enabledIDs.contains(id) || entry(for: id)?.manifest.isEnabledByDefault != false
    }

    @discardableResult
    public func register(_ type: any IsletPlugin.Type) async throws -> PluginEntry {
        try await register(manifest: type.manifest) { type.init(context: $0) }
    }

    @discardableResult
    public func register(
        manifest: PluginManifest,
        make: (PluginContext) -> any IsletPlugin
    ) async throws -> PluginEntry {
        guard manifest.hasValidID else { throw PluginRegistryError.invalidID(manifest.id) }
        guard entry(for: manifest.id) == nil else { throw PluginRegistryError.duplicateID(manifest.id) }

        let storageDirectory = storageRoot.appending(path: manifest.id, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)

        let context = PluginContext(
            manifest: manifest,
            storageDirectory: storageDirectory,
            settings: PluginSettings(pluginID: manifest.id, defaults: userDefaults)
        )
        let entry = PluginEntry(manifest: manifest, context: context, plugin: make(context))
        entries.append(entry)

        if isEnabled(manifest.id) {
            await transition(entry, toActive: true)
            ensureSelection()
        }
        return entry
    }

    public func setEnabled(_ enabled: Bool, for id: String) async {
        guard let entry = entry(for: id), isEnabled(id) != enabled else { return }

        if enabled {
            disabledIDs.remove(id)
            enabledIDs.insert(id)
        } else {
            enabledIDs.remove(id)
            disabledIDs.insert(id)
        }
        userDefaults.set(Array(disabledIDs).sorted(), forKey: disabledKey)
        userDefaults.set(Array(enabledIDs).sorted(), forKey: enabledKey)
        if !enabled {
            ensureSelection()
            updateScreenVisibility()
        }

        await transition(entry, toActive: enabled)
        ensureSelection()
        updateScreenVisibility()
    }

    public func setNotchExpanded(_ expanded: Bool, by notch: AnyObject) {
        if expanded {
            expandedNotches.insert(ObjectIdentifier(notch))
        } else {
            expandedNotches.remove(ObjectIdentifier(notch))
        }
        updateScreenVisibility()
    }

    public func deactivateAll() async {
        await withDiscardingTaskGroup { group in
            for entry in entries {
                group.addTask { await self.transition(entry, toActive: false) }
            }
        }
    }

    public func select(_ id: String?) {
        guard id == nil || (entry(for: id!) != nil && isEnabled(id!)) else { return }
        selectedID = id
        preferredID = id
        userDefaults.set(id, forKey: selectedKey)
        updateScreenVisibility()
    }

    private func updateScreenVisibility() {
        for entry in entries {
            let visible = !expandedNotches.isEmpty && entry.id == selectedID && isEnabled(entry.id)
            if entry.context.isScreenVisible != visible {
                entry.context.isScreenVisible = visible
            }
        }
    }

    @discardableResult
    public func selectNeighbor(_ direction: NavigationDirection) -> Bool {
        let enabled = enabledEntries
        guard let selectedID, let index = enabled.firstIndex(where: { $0.id == selectedID }) else { return false }
        let target = direction == .forward ? index + 1 : index - 1
        guard enabled.indices.contains(target) else { return false }
        select(enabled[target].id)
        return true
    }

    private func ensureSelection() {
        let enabled = enabledEntries
        let preferred = enabled.first { $0.id == preferredID }
        if let selectedID, enabled.contains(where: { $0.id == selectedID }), preferred == nil || selectedID == preferredID { return }
        selectedID = preferred?.id ?? enabled.first?.id
        updateScreenVisibility()
    }

    private func transition(_ entry: PluginEntry, toActive: Bool) async {
        let previous = entry.pendingTransition
        let task = Task { @MainActor in
            await previous?.value
            if toActive {
                guard !entry.state.isActive else { return }
                entry.state = .activating
                entry.context.beginActivation()
                do {
                    try await entry.plugin.activate()
                    entry.state = .active
                    entry.context.finishActivation()
                } catch {
                    await deactivate(entry)
                    entry.state = .failed(error)
                }
            } else {
                guard entry.state.isActive else { return }
                entry.state = .deactivating
                await deactivate(entry)
                entry.state = .inactive
            }
        }
        entry.pendingTransition = task
        await task.value
        if entry.pendingTransition == task {
            entry.pendingTransition = nil
        }
    }

    private func deactivate(_ entry: PluginEntry) async {
        entry.context.endActivation()
        await entry.plugin.deactivate()
        entry.context.clearStatus()
    }
}
