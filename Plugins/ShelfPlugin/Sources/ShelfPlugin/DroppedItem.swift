import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What a drag brings to the shelf or to AirDrop.
enum DroppedItem: Equatable, Sendable {
    case file(URL)
    case link(URL)
    case image(Data, fileExtension: String)
    case text(String)

    /// The types to ask for, best first. Asked for all of them at once, SwiftUI takes a file or link for an image or text because of its name. A browser also offers the image behind an address as TIFF.
    static let types: [UTType] = [.fileURL, .image, .tiff, .url, .plainText]

    /// Takes a list of providers for each of the types. An item that isn't of a type has an empty provider in its list.
    @MainActor
    static func load(from providers: [[NSItemProvider]]) async -> [DroppedItem] {
        var items: [DroppedItem] = []
        for index in 0..<(providers.map(\.count).max() ?? 0) {
            for list in providers where index < list.count {
                if let item = await load(from: list[index]) {
                    items.append(item)
                    break
                }
            }
        }
        return items
    }

    @MainActor
    private static func load(from provider: NSItemProvider) async -> DroppedItem? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            return await loadURL(from: provider).map(DroppedItem.file)
        } else if let image = await loadImage(from: provider) {
            return image
        } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                  let url = await loadURL(from: provider),
                  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            return .link(url)
        } else if provider.canLoadObject(ofClass: String.self) {
            return await loadText(from: provider).map(DroppedItem.text)
        }
        return nil
    }

    /// AirDrop sends images and links as files and doesn't take text. A file in a temporary place is copied, because it may be gone before a device is picked.
    func sendableURL(temporaryDirectory: URL = .temporaryDirectory) throws -> URL? {
        let folder = temporaryDirectory.appending(path: UUID().uuidString)
        switch self {
        case .file(let url):
            guard ShelfFileLocation.isTemporary(url, homeDirectory: .homeDirectory, temporaryDirectory: temporaryDirectory) else { return url }
            let copy = folder.appending(path: url.lastPathComponent)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: copy)
            return copy
        case .link(let url):
            return try Self.save(url.weblocData(), to: folder.appending(path: ShelfItemNaming.linkFileName(for: url)))
        case .image(let data, let fileExtension):
            return try Self.save(data, to: folder.appending(path: ShelfItemNaming.imageFileName(date: .now, fileExtension: fileExtension)))
        case .text:
            return nil
        }
    }

    private static func save(_ data: Data, to file: URL) throws -> URL {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
        return file
    }

    @MainActor
    private static func loadURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                continuation.resume(returning: url)
            }
        }
    }

    @MainActor
    private static func loadText(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: String.self) { text, _ in
                continuation.resume(returning: text)
            }
        }
    }

    @MainActor
    private static func loadImage(from provider: NSItemProvider) async -> DroppedItem? {
        guard let identifier = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }),
              let type = UTType(identifier)
        else { return nil }
        let data: Data? = await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
        guard let data else { return nil }
        if let fileExtension = type.preferredFilenameExtension, [UTType.png, .jpeg, .gif, .heic, .webP].contains(type) {
            return .image(data, fileExtension: fileExtension)
        }
        let png = await Task.detached { NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) }.value
        return png.map { .image($0, fileExtension: "png") }
    }
}

struct ItemDrop: DropDelegate {
    @Binding var isTargeted: Bool
    let receive: @MainActor ([DroppedItem]) async -> Void

    func dropEntered(info: DropInfo) {
        isTargeted = true
    }

    func dropExited(info: DropInfo) {
        isTargeted = false
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        let providers = DroppedItem.types.map { info.itemProviders(for: [$0]) }
        Task { @MainActor in
            await receive(DroppedItem.load(from: providers))
        }
        return true
    }
}

extension URL {
    /// The contents of a file that opens this link.
    func weblocData() throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: ["URL": absoluteString], format: .xml, options: 0)
    }
}
