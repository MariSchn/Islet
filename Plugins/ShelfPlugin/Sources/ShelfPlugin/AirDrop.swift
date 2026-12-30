import AppKit

@MainActor
enum AirDrop {
    private static let service = NSSharingService(named: .sendViaAirDrop)

    static var icon: NSImage? { service?.image }

    /// Opens the picker with the devices nearby.
    static func send(_ items: [URL]) {
        let items = items.map(sendable)
        guard let service, service.canPerform(withItems: items) else { return }
        service.perform(withItems: items)
    }

    /// A phone opens a link, but not the file of a saved link.
    static func sendable(_ url: URL) -> URL {
        guard url.pathExtension == "webloc", let data = try? Data(contentsOf: url),
              let link = try? PropertyListDecoder().decode([String: String].self, from: data)["URL"]
        else { return url }
        return URL(string: link) ?? url
    }
}
