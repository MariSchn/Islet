import AppKit
import UniformTypeIdentifiers

/// What a drag brings to the shelf or to AirDrop.
enum DroppedItem: Equatable, Sendable {
    case file(URL)
    case link(URL)
    case image(Data, fileExtension: String)
    case text(String)

    @MainActor
    static func load(from providers: [NSItemProvider]) async -> [DroppedItem] {
        var items: [DroppedItem] = []
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                if let url = await loadURL(from: provider) {
                    items.append(.file(url))
                }
            } else if let image = await loadImage(from: provider) {
                items.append(image)
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                      let url = await loadURL(from: provider),
                      let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                items.append(.link(url))
            } else if provider.canLoadObject(ofClass: String.self), let text = await loadText(from: provider) {
                items.append(.text(text))
            }
        }
        return items
    }

    /// AirDrop sends an image as a file and doesn't take text.
    func sendableURL() throws -> URL? {
        switch self {
        case .file(let url), .link(let url):
            return url
        case .image(let data, let fileExtension):
            let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: ShelfItemNaming.imageFileName(date: .now, fileExtension: fileExtension))
            try data.write(to: file)
            return file
        case .text:
            return nil
        }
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
